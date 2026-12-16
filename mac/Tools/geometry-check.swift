import Foundation
import Metal
import simd
@main enum Verify {
    static func main() throws {
        let gpu=try checked(MTLCreateSystemDefaultDevice(),"GPU")
        let world=try World(gpu,path: URL(fileURLWithPath:CommandLine.arguments[1]))
        let src="""
        #include <metal_stdlib>
        #include <metal_raytracing>
        using namespace metal;
        using namespace raytracing;
        kernel void test(instance_acceleration_structure tree [[buffer(0)]], device float *dst [[buffer(1)]],uint tid [[thread_position_in_grid]]) {
           ray r;
           // Shoot between the meeting stiles, never through the glass
           // (transparent panes are excluded from the opaque AS).
           bool terrace=tid>=3;
           float x=float(tid%3)-1.f;
           r.origin=terrace?float3(6.211f+x*.005f,5.21f,16.4f):float3(9.086f+x*.005f,2.12f,-9.11f);
           r.direction=float3(0,0,terrace?1.f:-1.f);
           r.min_distance=.001f;r.max_distance=18.f;
           intersector<triangle_data,instancing> tracer;
           tracer.assume_geometry_type(geometry_type::triangle);
           auto hit=tracer.intersect(r,tree,0xff);
           dst[tid]=hit.type==intersection_type::none?-1.f:hit.distance;
        }
        """
        let fn=try gpu.makeLibrary(source:src,options:nil).makeFunction(name:"test")!
        let pipeline=try gpu.makeComputePipelineState(function:fn)
        var closed:[Float]=[]
        for n in 0...2 {
            let draw=world.queue.makeCommandBuffer()!
            let cfg=world.rigs(Vec4(repeating:n==1 ? 1 : 0))
            try world.updateTrees(draw,cfg,n)
            let output=gpu.makeBuffer(length:24)!
            let e=draw.makeComputeCommandEncoder()!
            e.setComputePipelineState(pipeline)
            e.setAccelerationStructure(world.acceleration,bufferIndex:0)
            for b in world.geometries { e.useResource(b,usage:.read) }
            e.setBuffer(output,offset:0,index:1)
            e.dispatchThreads(.init(width:6,height:1,depth:1),threadsPerThreadgroup:.init(width:6,height:1,depth:1))
            e.endEncoding()
            draw.commit();draw.waitUntilCompleted()
            if let error=draw.error{throw error}
            let obs=Array(UnsafeBufferPointer(start:output.contents().assumingMemoryBound(to:Float.self),count:6))
            print("sample",n,obs)
            guard obs.allSatisfy({$0.isFinite && ($0 == -1 || ($0>0.05 && $0<18))}) else{throw Failure("Invalid intersection")}
            if n==0 {
                guard obs.allSatisfy({$0>1.9 && $0<2.4}) else{throw Failure("Missing closed stile")}
                closed=obs
            }else if n==1 {
                guard obs.allSatisfy({$0 == -1 || $0>2.4}) else{throw Failure("Opening still blocked")}
            }else if obs != closed { throw Failure("Sliding doors did not return") }
        }
        print("scene ok",world.config.nv,"vertices",gpu.currentAllocatedSize >> 20,"MiB")
    }
}
