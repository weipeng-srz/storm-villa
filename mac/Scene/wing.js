import { furnishSocial } from './socialWing.js'
import { guestRoom } from './guest.js'
import { atelier } from './atelier.js'
import { furnishPrivate } from './privateWing.js'
export function furnishWing(i,m,lights){
  if(i<3)return furnishSocial(i,m,lights)
  if(i<6)return furnishPrivate(i,m,lights)
  if(i===6)return guestRoom(m,lights)
  if(i===7)return atelier(m,lights)
}
