// Validate the exact runtime shader source used by build.sh and Renderer.swift.
//
//   swift mac/Tools/compile-shader.swift <file>... [options]
//   swift mac/Tools/compile-shader.swift <app>/Contents/Resources/lighting.metal
//   swift mac/Tools/compile-shader.swift mac/Shaders/{Shared,...}.metal
//
// The validator is fail-closed:
//   * every input must exist, be non-empty UTF-8 and contain shader code;
//   * top-level delimiters must balance;
//   * individual shader sources must keep build.sh's dependency order
//     (Shared first, then the rest of the canonical list);
//   * required entry functions must exist in their expected source file (or
//     anywhere for a concatenated lighting.metal bundle) with the kind that
//     Renderer.swift / Rain.swift look up (vertex, fragment or kernel);
//   * entry functions, helper function definitions and top-level types must
//     not be defined twice;
//   * a device-side Metal compile (the same makeLibrary(source:) call used by
//     Renderer.swift) must succeed, export the expected entry functions and
//     must not silently produce an empty library.
//
// Exit codes: 0 ok (or device compile skipped with CAPE_SKIP_SHADER_CHECK=1),
// 1 shader validation/compilation failure, 2 usage error,
// 3 no Metal device available for the device compile.
//
// Required entries mirror Renderer.swift (geometry, paint, glazing,
// bendLeaves, gatherLight, diffuseFilter, illuminate, film, filmNoGlass,
// temporal, luminous, develop) and Rain.swift (rainRing/rainTrace/rainSheet
// vertex+fragment pairs and rainEmit).

import Foundation
import Darwin
import Metal

// Build order from mac/build.sh. Keep in sync with its explicit list.
let canonicalShaders = ["Shared", "Botany", "Gallery", "House", "Kitchen", "Clouds",
  "Surfaces", "Paving", "Water", "Ocean", "Rain", "Droplets", "Cove", "Pipeline",
  "Reflections", "Light", "Transport", "Glazing", "Film"]

// Entry points the Swift runtime looks up by name. The kind is the MSL
// stage that Renderer.swift/Rain.swift expects for that lookup.
let entryRequirements: [String: [(name: String, kind: String)]] = [
  "Pipeline": [("bendLeaves", "kernel"), ("geometry", "vertex"), ("paint", "fragment"), ("glazing", "fragment")],
  "Film": [("temporal", "kernel"), ("luminous", "kernel"), ("develop", "kernel")],
  "Glazing": [("film", "kernel"), ("filmNoGlass", "kernel")],
  "Light": [("illuminate", "kernel")],
  "Transport": [("gatherLight", "kernel"), ("diffuseFilter", "kernel")],
  "Rain": [("rainRingVertex", "vertex"), ("rainRingFragment", "fragment"),
    ("rainTraceVertex", "vertex"), ("rainTraceFragment", "fragment"),
    ("rainSheetVertex", "vertex"), ("rainSheetFragment", "fragment"), ("rainEmit", "kernel")]
]

let usage = """
usage: swift mac/Tools/compile-shader.swift [options] <file>...

  <file>...          One concatenated lighting.metal bundle, or shader source
                     files in build.sh order (Shared.metal first).
  --bundle           Treat the concatenated source as the full runtime bundle
                     and require every runtime entry function.
  --partial          Do not assume a single non-canonical file is a full bundle
                     (only check --require entries for it).
  --require <name>   Also require this entry function (repeatable; commas ok).
  --verbose          Print the static entry list and compiled function names.
  --help             Show this text.

Exit codes: 0 ok, 1 shader validation/compile failure, 2 usage error,
3 no Metal device. CAPE_SKIP_SHADER_CHECK=1 runs the static checks and skips
only the device compile.
"""

struct Options {
  var files: [String] = []
  var bundle = false
  var partial = false
  var verbose = false
  var require: [String] = []
}

struct SourceFile {
  let path: String
  let display: String
  let raw: String
  let cleaned: String
  let newlineCount: Int
}

struct Definition {
  enum Kind {
    case entry(String) // vertex / fragment / kernel
    case function
    case type
  }
  let kind: Kind
  let name: String
  let signature: String
  let file: String
  let line: Int
  var kindName: String {
    switch kind {
    case .entry(let k): return k
    case .function: return "helper"
    case .type: return "type"
    }
  }
}

struct ToolFailure: Error {
  let code: Int32
  let message: String
}

func usageFailure(_ message: String) -> ToolFailure {
  ToolFailure(code: 2, message: "usage error: \(message)\n\n\(usage)")
}

func parseArguments(_ args: [String]) throws -> Options {
  var options = Options()
  var i = 0
  while i < args.count {
    let arg = args[i]
    switch arg {
    case "--help", "-h":
      print(usage)
      exit(0)
    case "--bundle":
      options.bundle = true
    case "--partial":
      options.partial = true
    case "--verbose":
      options.verbose = true
    case "--require":
      guard i + 1 < args.count else { throw usageFailure("--require needs an entry name") }
      i += 1
      options.require += args[i].split(separator: ",").map(String.init).filter { !$0.isEmpty }
    case _ where arg.hasPrefix("--require="):
      options.require += arg.dropFirst("--require=".count).split(separator: ",").map(String.init).filter { !$0.isEmpty }
    case _ where arg.hasPrefix("-"):
      throw usageFailure("unknown option \(arg)")
    default:
      options.files.append(arg)
    }
    i += 1
  }
  guard !options.files.isEmpty else { throw usageFailure("no shader source files given") }
  return options
}

func shaderName(_ path: String) -> String {
  var name = URL(fileURLWithPath: path).lastPathComponent
  if name.hasSuffix(".metal") { name.removeLast(".metal".count) }
  return name
}

func readSource(_ path: String) throws -> SourceFile {
  let url = URL(fileURLWithPath: path)
  let data: Data
  do { data = try Data(contentsOf: url) } catch {
    throw ToolFailure(code: 1, message: "cannot read \(path): \(error.localizedDescription)")
  }
  guard !data.isEmpty else { throw ToolFailure(code: 1, message: "\(path): empty file") }
  guard let raw = String(data: data, encoding: .utf8) else {
    throw ToolFailure(code: 1, message: "\(path): not valid UTF-8")
  }
  let cleaned = stripDirectives(stripCommentsAndStrings(raw))
  guard !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
    throw ToolFailure(code: 1, message: "\(path): no shader code (empty or comments only)")
  }
  return SourceFile(path: path, display: URL(fileURLWithPath: path).lastPathComponent,
    raw: raw, cleaned: cleaned, newlineCount: raw.filter { $0 == "\n" }.count)
}

// Replace comments and string/char literals with spaces, preserving newlines
// so reported line numbers stay accurate. Shaders are plain MSL; this is
// intentionally a small lexer, not a C preprocessor.
func stripCommentsAndStrings(_ source: String) -> String {
  let chars = Array(source)
  var out = String()
  out.reserveCapacity(source.count)
  var i = 0
  while i < chars.count {
    let c = chars[i]
    if c == "/", i + 1 < chars.count, chars[i + 1] == "/" {
      i += 2
      while i < chars.count, chars[i] != "\n" { out.append(" "); i += 1 }
      continue
    }
    if c == "/", i + 1 < chars.count, chars[i + 1] == "*" {
      i += 2
      while i + 1 < chars.count, !(chars[i] == "*" && chars[i + 1] == "/") {
        out.append(chars[i] == "\n" ? "\n" : " ")
        i += 1
      }
      if i + 1 < chars.count { i += 2 } else { i = chars.count }
      continue
    }
    if c == "\"" || c == "'" {
      let quote = c
      out.append(" ")
      i += 1
      while i < chars.count {
        let d = chars[i]
        if d == "\\" { i += 2; continue }
        if d == quote { i += 1; break }
        out.append(d == "\n" ? "\n" : " ")
        i += 1
      }
      continue
    }
    out.append(c)
    i += 1
  }
  return out
}

// Preprocessor lines cannot affect top-level parsing here; remove them while
// preserving line count. #include/#pragma are checked by the device compiler.
func stripDirectives(_ source: String) -> String {
  source.split(separator: "\n", omittingEmptySubsequences: false).map { line in
    let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
    return trimmed.first == "#" ? "" : String(line)
  }.joined(separator: "\n")
}

func checkDelimiters(_ file: SourceFile) -> [String] {
  var stack: [(Character, Int)] = []
  let match: [Character: Character] = [")": "(", "]": "[", "}": "{"]
  var line = 1
  var errors: [String] = []
  for c in file.cleaned {
    if c == "\n" { line += 1; continue }
    if c == "(" || c == "[" || c == "{" { stack.append((c, line)) }
    else if let open = match[c] {
      guard let top = stack.popLast() else {
        errors.append("\(file.display):\(line): unmatched '\(c)'")
        continue
      }
      if top.0 != open {
        errors.append("\(file.display):\(line): '\(c)' closes '\(top.0)' from line \(top.1)")
      }
    }
  }
  if let top = stack.last {
    errors.append("\(file.display):\(top.1): unclosed '\(top.0)'")
  }
  return errors
}

func identifier(_ token: String) -> String {
  let allowed = token.filter { $0.isLetter || $0.isNumber || $0 == "_" }
  return allowed
}

func lastIdentifier(_ text: String) -> String? {
  let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
  for token in tokens.reversed() {
    let id = identifier(token)
    if !id.isEmpty, let first = id.first, first.isLetter || first == "_" { return id }
  }
  return nil
}

// Record a definition for a top-level header that ended at '{'. Only headers
// that start at brace depth 0 reach this function, so nested blocks inside
// function bodies are ignored.
func parseHeader(_ raw: String, startLine: Int, file: String, into defs: inout [Definition], errors: inout [String]) {
  let header = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  guard !header.isEmpty else { return }
  let tokens = header.split(separator: " ").map(String.init)
  guard let first = tokens.first else { return }
  if ["struct", "class", "enum", "union"].contains(first) {
    if tokens.count >= 2 {
      let name = identifier(tokens[1])
      if !name.isEmpty {
        defs.append(Definition(kind: .type, name: name, signature: name, file: file, line: startLine))
      }
    }
    return
  }
  if ["constant", "using", "typedef", "namespace", "template", "extern"].contains(first) { return }
  guard let paren = header.firstIndex(of: "(") else { return }
  let prefix = String(header[..<paren])
  if prefix.contains("=") { return } // variable initializer that happens to contain a call
  guard let name = lastIdentifier(prefix) else { return }
  let entryKinds = ["vertex", "fragment", "kernel"]
  let isEntry = entryKinds.contains(first)
  if isEntry && tokens.count < 3 { return }
  // Extract the parameter list between the first '(' and its matching ')'
  // for overload-aware duplicate detection.
  var depth = 0
  var params = ""
  var closed = false
  for ch in header[paren...] {
    if ch == "(" {
      depth += 1
      if depth == 1 { continue }
    }
    if ch == ")" {
      depth -= 1
      if depth == 0 { closed = true; break }
    }
    if depth >= 1 { params.append(ch) }
  }
  if !closed {
    errors.append("\(file):\(startLine): malformed parameter list for \(name)")
    return
  }
  let normalized = params.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
  let kind: Definition.Kind = isEntry ? .entry(first) : .function
  defs.append(Definition(kind: kind, name: name, signature: "\(name)(\(normalized))", file: file, line: startLine))
}

func scanDefinitions(_ file: SourceFile) -> (defs: [Definition], errors: [String]) {
  let chars = Array(file.cleaned)
  var defs: [Definition] = []
  var errors: [String] = []
  var depth = 0
  var line = 1
  var headerLine = 1
  var header = ""
  var i = 0
  while i < chars.count {
    let c = chars[i]
    if c == "\n" { line += 1 }
    if depth == 0 {
      if c == ";" { header = ""; i += 1; continue }
      if c == "{" {
        let h = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if !h.isEmpty { parseHeader(h, startLine: headerLine, file: file.display, into: &defs, errors: &errors) }
        header = ""
        depth = 1
        i += 1
        continue
      }
      if c == "}" { header = ""; i += 1; continue }
      if header.isEmpty {
        if !c.isWhitespace { headerLine = line; header.append(c) }
      } else {
        header.append(c)
      }
      i += 1
      continue
    }
    if c == "{" { depth += 1 }
    else if c == "}" {
      depth -= 1
      if depth == 0 { header = "" }
    }
    i += 1
  }
  if depth != 0 { errors.append("\(file.display): unbalanced braces (final depth \(depth))") }
  return (defs, errors)
}

func allRequiredEntries() -> [(name: String, kind: String)] {
  var result: [(name: String, kind: String)] = []
  for shader in canonicalShaders {
    result += entryRequirements[shader] ?? []
  }
  return result
}

func kindDescription(_ d: Definition) -> String {
  switch d.kind {
  case .entry(let k): return k
  case .function: return "helper"
  case .type: return "type"
  }
}

func location(_ d: Definition) -> String {
  "\(d.file):\(d.line)"
}

func findLine(_ line: Int, starts: [Int]) -> Int? {
  var found: Int? = nil
  for (i, start) in starts.enumerated() where start <= line { found = i }
  return found
}

// Rewrite Metal's concatenated "program_source:line:col:" diagnostics to the
// input file and local line number so build logs point at the real shader.
func annotateCompileError(_ message: String, files: [SourceFile], starts: [Int]) -> String {
  guard let regex = try? NSRegularExpression(pattern: "program_source:(\\d+):(\\d+):") else { return message }
  let ns = message as NSString
  let matches = regex.matches(in: message, range: NSRange(location: 0, length: ns.length))
  var result = message
  for match in matches.reversed() {
    let lineString = ns.substring(with: match.range(at: 1))
    let column = ns.substring(with: match.range(at: 2))
    guard let line = Int(lineString), let index = findLine(line, starts: starts) else { continue }
    let local = line - starts[index] + 1
    let replacement = "\(files[index].path):\(local):\(column):"
    if let range = Range(match.range, in: result) {
      result.replaceSubrange(range, with: replacement)
    }
  }
  return result
}

func run() throws {
  let options = try parseArguments(Array(CommandLine.arguments.dropFirst()))
  let files = try options.files.map(readSource)
  let names = files.map { shaderName($0.path) }
  let canonicalSet = Set(canonicalShaders)
  let canonicalIndex = Dictionary(uniqueKeysWithValues: canonicalShaders.enumerated().map { ($1, $0) })

  // ---- static validation -------------------------------------------------
  var errors: [String] = []
  var defsByFile: [[Definition]] = []
  for file in files {
    errors += checkDelimiters(file)
    let scanned = scanDefinitions(file)
    defsByFile.append(scanned.defs)
    errors += scanned.errors
  }

  // Input-file / dependency-order checks for individual shader sources.
  let singleUnknown = files.count == 1 && !canonicalSet.contains(names[0])
  let bundleMode = options.bundle || (singleUnknown && !options.partial)
  var seenCanonical: [String: Int] = [:]
  var previousCanonicalIndex = -1
  var previousCanonicalName = ""
  if files.count > 1 {
    if names.contains("lighting") {
      errors.append("lighting.metal is an already-concatenated bundle; pass it alone or pass shader sources")
    }
    for (position, name) in names.enumerated() where canonicalSet.contains(name) {
      if let earlier = seenCanonical[name] {
        errors.append("duplicate input shader \(name).metal (positions \(earlier + 1) and \(position + 1))")
        continue
      }
      seenCanonical[name] = position
      guard let index = canonicalIndex[name] else { continue }
      if index < previousCanonicalIndex {
        errors.append("dependency order: \(name).metal must precede \(previousCanonicalName).metal (expected order: \(canonicalShaders.joined(separator: ", ")))")
      }
      previousCanonicalIndex = index
      previousCanonicalName = name
    }
    if let sharedPosition = names.firstIndex(of: "Shared"), sharedPosition != 0 {
      errors.append("dependency order: Shared.metal must be the first input file (is position \(sharedPosition + 1)); it provides metal_stdlib/raytracing, Frame, VertexOut and Surface")
    }
  }

  // ---- symbol extraction and duplicate detection -------------------------
  var entriesByName: [String: [Definition]] = [:]
  var helpersByName: [String: [Definition]] = [:]
  var helperBySignature: [String: [Definition]] = [:]
  var typesByName: [String: [Definition]] = [:]
  for defs in defsByFile {
    for d in defs {
      switch d.kind {
      case .entry: entriesByName[d.name, default: []].append(d)
      case .function:
        helpersByName[d.name, default: []].append(d)
        helperBySignature[d.signature, default: []].append(d)
      case .type: typesByName[d.name, default: []].append(d)
      }
    }
  }
  for (name, list) in entriesByName where list.count > 1 {
    errors.append("duplicate entry function '\(name)': " + list.map(location).joined(separator: " and "))
  }
  for (signature, list) in helperBySignature where list.count > 1 {
    errors.append("duplicate function definition '\(signature)': " + list.map(location).joined(separator: " and "))
  }
  for (name, list) in typesByName where list.count > 1 {
    errors.append("duplicate type '\(name)': " + list.map(location).joined(separator: " and "))
  }
  for name in entriesByName.keys.sorted() where helpersByName[name] != nil {
    let entryLocations = entriesByName[name]!.map(location).joined(separator: ", ")
    let helperLocations = helpersByName[name]!.map(location).joined(separator: ", ")
    errors.append("entry function '\(name)' at \(entryLocations) collides with helper definition at \(helperLocations)")
  }

  // ---- required entry functions -----------------------------------------
  let allCanonicalPresent = canonicalSet.isSubset(of: Set(names))
  var perFileRequirements: [(fileIndex: Int, name: String, kind: String)] = []
  if files.count > 1 || options.bundle || canonicalSet.contains(names[0]) {
    for (i, name) in names.enumerated() {
      guard let requirements = entryRequirements[name] else { continue }
      for r in requirements { perFileRequirements.append((i, r.name, r.kind)) }
    }
  }
  var globalRequirements: [(name: String, kind: String?)] = []
  if bundleMode || options.bundle || allCanonicalPresent {
    globalRequirements += allRequiredEntries().map { ($0.name, Optional($0.kind)) }
  }
  for extra in options.require { globalRequirements.append((extra, nil)) }
  let knownKinds = Dictionary(uniqueKeysWithValues: allRequiredEntries().map { ($0.name, $0.kind) })
  var reportedMissing = Set<String>()
  var reportedKinds = Set<String>()

  for req in perFileRequirements {
    let fileEntries = defsByFile[req.fileIndex].filter { if case .entry = $0.kind { return true } else { return false } }
    let found = fileEntries.filter { $0.name == req.name }
    if found.isEmpty {
      errors.append("\(files[req.fileIndex].display): missing required \(req.kind) entry function '\(req.name)'")
      reportedMissing.insert(req.name)
    } else if !found.contains(where: { kindDescription($0) == req.kind }) {
      errors.append("\(files[req.fileIndex].display): entry function '\(req.name)' must be \(req.kind), found \(found.map(kindDescription).joined(separator: "/")) at \(found.map(location).joined(separator: ", "))")
      reportedKinds.insert(req.name)
    }
  }
  for req in globalRequirements {
    let found = entriesByName[req.name] ?? []
    if found.isEmpty {
      if !reportedMissing.contains(req.name) {
        errors.append("missing required entry function '\(req.name)'" + (req.kind.map { " (\($0))" } ?? ""))
      }
      continue
    }
    if let expected = req.kind ?? knownKinds[req.name], !found.contains(where: { kindDescription($0) == expected }) {
      if reportedKinds.contains(req.name) { continue }
      errors.append("entry function '\(req.name)' must be \(expected), found \(found.map(kindDescription).joined(separator: "/")) at \(found.map(location).joined(separator: ", "))")
    }
  }

  // Union of every required name, used for the summary and compiled check.
  var requiredNames = Set<String>()
  for r in perFileRequirements { requiredNames.insert(r.name) }
  for r in globalRequirements { requiredNames.insert(r.name) }
  let staticEntries = defsByFile.flatMap { $0 }.filter { if case .entry = $0.kind { return true } else { return false } }
  let staticEntryNames = Set(staticEntries.map { $0.name })
  let showBundle = bundleMode || options.bundle
  let requireAll = bundleMode || options.bundle || allCanonicalPresent
  let expectFunctions = requireAll || !requiredNames.isEmpty || !staticEntryNames.isEmpty

  if !errors.isEmpty {
    let bullets = errors.map { "  - \($0)" }.joined(separator: "\n")
    throw ToolFailure(code: 1, message: "static validation failed (\(errors.count) issue(s)):\n\(bullets)")
  }

  if options.verbose {
    print("compile-shader: static ok; \(files.count) source(s), \(staticEntryNames.count) entry function(s), \(requiredNames.count) required")
    for (i, file) in files.enumerated() {
      let entries = defsByFile[i].filter { if case .entry = $0.kind { return true } else { return false } }.map { "\($0.name)[\(kindDescription($0))]" }
      print("compile-shader: \(file.display): \(entries.isEmpty ? "(no entries)" : entries.joined(separator: ", "))")
    }
  }

  // ---- device compile ----------------------------------------------------
  let environment = ProcessInfo.processInfo.environment
  if environment["CAPE_SKIP_SHADER_CHECK"] == "1" {
    FileHandle.standardError.write("compile-shader: CAPE_SKIP_SHADER_CHECK=1; static checks passed, device compile skipped\n".data(using: .utf8)!)
    print("compile-shader OK (device compile skipped): mode=\(showBundle ? "bundle" : "sources") sources=\(files.count) entries=\(staticEntryNames.count) required=\(requiredNames.count)/\(requiredNames.count)")
    return
  }
  guard let gpu = MTLCreateSystemDefaultDevice() else {
    throw ToolFailure(code: 3, message: "no Metal device available for the device compile; offline xcrun metal is not provided by the command line tools either. Set CAPE_SKIP_SHADER_CHECK=1 to skip the device compile explicitly.")
  }
  let source = files.map { $0.raw }.joined(separator: "\n")
  let starts: [Int] = {
    var result: [Int] = []
    var line = 1
    for file in files {
      result.append(line)
      line += file.newlineCount + 1
    }
    return result
  }()

  let library: MTLLibrary
  do {
    library = try gpu.makeLibrary(source: source, options: nil)
  } catch {
    let details = annotateCompileError(error.localizedDescription, files: files, starts: starts)
    throw ToolFailure(code: 1, message: "Metal compilation failed on \(gpu.name) (\(files.count) source(s), \(files.reduce(0) { $0 + $1.newlineCount + 1 }) lines):\n\(details)")
  }

  // ---- compiled library assertions --------------------------------------
  let compiledNames = Set(library.functionNames)
  var compiledErrors: [String] = []
  if expectFunctions && compiledNames.isEmpty {
    compiledErrors.append("compiled library exported no entry functions (expected \(requiredNames.count) required, \(staticEntryNames.count) statically found)")
  }
  let staticMissing = staticEntryNames.subtracting(compiledNames).sorted()
  if !staticMissing.isEmpty {
    compiledErrors.append("device compiler did not export statically found entry function(s): \(staticMissing.joined(separator: ", "))")
  }
  let requiredMissing = requiredNames.subtracting(compiledNames).sorted()
  if !requiredMissing.isEmpty {
    compiledErrors.append("compiled library is missing required entry function(s): \(requiredMissing.joined(separator: ", "))")
  }
  let unexpected = compiledNames.subtracting(staticEntryNames).sorted()
  if !unexpected.isEmpty {
    compiledErrors.append("device compiler exported entry function(s) not found by the static scan: \(unexpected.joined(separator: ", "))")
  }
  if !compiledErrors.isEmpty {
    throw ToolFailure(code: 1, message: "compiled library validation failed (\(compiledErrors.count) issue(s)):\n" + compiledErrors.map { "  - \($0)" }.joined(separator: "\n"))
  }

  if options.verbose {
    print("compile-shader: device \(gpu.name); compiled functions: \(library.functionNames.sorted().joined(separator: ", "))")
  }
  let requiredFound = requiredNames.intersection(compiledNames).count
  print("compile-shader OK: device=\"\(gpu.name)\" mode=\(showBundle ? "bundle" : "sources") sources=\(files.count) entries=\(staticEntryNames.count) functions=\(compiledNames.count) required=\(requiredFound)/\(requiredNames.count)")
}

do {
  try run()
} catch let failure as ToolFailure {
  let prefix = failure.code == 2 ? "compile-shader " : "compile-shader FAILED: "
  FileHandle.standardError.write((prefix + failure.message + "\n").data(using: .utf8)!)
  exit(failure.code)
} catch {
  FileHandle.standardError.write("compile-shader FAILED: \(error.localizedDescription)\n".data(using: .utf8)!)
  exit(1)
}
