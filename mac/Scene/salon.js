import { Joinery } from './interiorModel.js'
import { roomMesh } from './roomFinish.js'
import { teaRoom, reception, bedroom } from './salonRooms.js'

// Cabinet and seating footprints in estate coordinates. Navigation adds
// the camera radius, so these bounds describe the actual furniture.
export const courtSolids=[
  // Library and tea room
  [0,.55,1.03,-14.56,-11.82],
  [0,1.56,2.78,-14.13,-12.97],
  [0,3.01,3.62,-13.48,-12.87],
  [0,3.94,5.09,-14.27,-13.11],
  [0,5.23,5.92,-12.61,-11.92],
  [0,.72,5.82,-20.04,-19.55],
  [0,1.34,4.91,-18.88,-17.31],
  // Reception room
  [0,6.44,7.08,-14.39,-12.17],
  [0,10.46,14.71,-14.52,-13.47],
  [0,11.38,13.71,-13.01,-12.17],
  [0,14.23,15.31,-13.09,-12.02],
  [0,6.48,7.18,-19.78,-17.21],
  [0,7.64,15.03,-20.04,-19.47],
  [0,8.42,9.5,-18.56,-17.38],
  [0,9.92,11.65,-18.56,-17.65],
  [0,12.13,13.27,-18.58,-17.42],
  [0,14.66,15.41,-18.27,-17.52],
  // Bedroom
  [1,6.55,12.68,-20.06,-19.79],
  [1,8.31,10.91,-19.93,-17.46],
  [1,7.27,8.15,-19.75,-19.01],
  [1,11.07,11.95,-19.75,-19.01],
  [1,8.64,10.58,-17.41,-16.94],
  [1,14.74,15.49,-19.99,-17.14],
  [1,6.66,7.29,-12.58,-11.95],
  [1,7.87,10.08,-14.33,-13.13],
  [1,10.47,11.03,-13.74,-13.18],
  [1,12.42,14.86,-12.65,-11.95],
  [1,13.21,14.03,-13.38,-12.61]
]

// World-space centres of the practical lights as explicit six-field fittings:
// [x, worldY, z, finalPower, profile, radius]. The final power already carries
// the fixture gain (raw power x 1.58), so the baker uses it as authored.
// Table lamps keep the fabric-shade treatment (0, .148); the pewter/iron
// reading lamps and the three bronze lanterns are downlights (1, .10).
export const courtLights=[
  [3.315,2.076,-13.175,1.2324,1,.10],
  [3.14,2.94,-18.105,1.4536,0,.148],
  [6.81,2.265,-13.16,.9796,0,.148],
  [10.745,2.093,-14.02,1.343,1,.10],
  [14.445,2.135,-14.02,1.4536,0,.148],
  // Three bronzed reception lanterns; each hung shade carries its own glow disc.
  [10.78,2.919,-18.075,1.3588,1,.10],
  [10.176,3.037,-18.075,1.3588,1,.10],
  [11.384,3.037,-18.075,1.3588,1,.10],
  [13.83,2.219,-19.72,1.1218,0,.148],
  [7.71,5.512,-19.35,1.3272,0,.148],
  [11.51,5.512,-19.35,1.3272,0,.148],
  [10.75,5.485,-13.46,1.0428,1,.10],
  [14.47,5.644,-12.30,1.1692,1,.10]
]

export function furnishCourt(parent){
  // The matching wall batch in residence.js already carries the lights.
  for(const [name,y,build] of [
    ['Tea room',.96,teaRoom],
    ['Court lounge',.96,reception],
    ['Sea suite',4.44,bedroom]
  ]){
    const furniture=new Joinery()
    build(furniture)
    roomMesh(parent,furniture,{name,y})
  }
}
