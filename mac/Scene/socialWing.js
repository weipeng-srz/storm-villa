import { kitchen } from './socialWingKitchen.js'
import { dining } from './socialWingDining.js'
import { library } from './socialWingLibrary.js'

// Shared with the order of the ground-floor rooms in plan.js.
const rooms=[kitchen,dining,library]
export function furnishSocial(i,m,lights){ rooms[i](m,lights) }
