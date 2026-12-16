import {bath} from './privateWingBath.js'
import {dressing} from './privateWingDressing.js'
import {cinema} from './privateWingCinema.js'

const rooms=[bath,dressing,cinema]
export function furnishPrivate(i,m,lights){
  rooms[i-3](m,lights)
}
