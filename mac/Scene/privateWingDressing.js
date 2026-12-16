import {finish} from './interiorModel.js'
import {pi,tau,k,band,trim,grasses,folded,paint,fabric} from './privateWingCraft.js'

const fabrics=['83827a','363438','b7ad96','777a6e','e4dacb','45454b','ba906a','5a6669','cfc1ad']
const hides=['513830','a4603b','342d2b','7b5845','43554a']
const cloth=i=>fabric(fabrics[i%fabrics.length])
const leather=i=>paint(hides[i%hides.length])

// Garment shoulder widths are driven by the hanger, but the lower fold
// count and hem length vary independently on either side of the aisle.
function hanging(m,x,i,long){
  const len=(long?1.206:.752)+m.random()*.149
  const mat=cloth(i),dy=1.959,phase=m.random()*tau
  const jacket=i%3===1
  m.path([[x,2.099,.027],[x,2.133,.007],[x,2.129,-.024],[x,2.093,-.026],[x,2.065,0],[x,1.99,0]],.0035,k.brass,false,12,4)
  m.path([[x,1.89,-.198],[x,1.958,-.127],[x,1.997,0],[x,1.958,.127],[x,1.89,.198]],.015,k.teak,false,12,6)
  const shape=(s,t)=>{
    const a=s*tau
    const depth=.243-.037*Math.max(0,1-t*1.51)
    const shoulder=Math.min(1,.378+t*5.91)
    const ripple=.007*Math.cos(7*a+phase+t)+.003*Math.sin(11*a+phase*.721-t*1.56)
    const fold=(.38+Math.sin(pi*t*.66))*ripple
    return [x+(.036+1.38*fold)*Math.sin(a)*shoulder,dy-len*t-.039*Math.cos(a)**2*(1-t)+.017*Math.sin(a*3.+phase)*t,
      (depth+.043*(1.-t)+fold)*Math.cos(a)*shoulder]
  }
  m.sheet(22,12,shape,mat,(s,t)=>[s*1.08,t*len])
  for(const side of [-1,1]){
    const top=.187*side
    m.sheet(9,7,(s,t)=>{
      const a=s*tau,drift=.046*Math.sin(3.47*t)+.017*Math.sin(phase+t)
      const rad=.029+.034*(1-t)+.006*Math.sin(6*a+phase+t)
      return [x+rad*.778*Math.sin(a)+.014*Math.sin(3.7*t+phase),dy-.077-(.463+.105*Math.sin(phase))*t,top+side*drift+rad*Math.cos(a)]
    },mat)
    const a=side>0?.035:.462
    m.path([0,.09,.32,.68].map(t=>shape(a,t)),.0021,cloth(i+(jacket?2:0)),false,8,4)
  }
  m.box(x,dy-.001,.005,.051,.061,.174,mat,.016)
  if(jacket)for(let j=0;j<3;j++)m.ball(x,dy-.186-.105*j,.237,.005,.006,.004,k.brass,0,7)
}

function handbag(m,x,y,z,i,size=1){
  const w=.327*size,h=.245*size,d=.159*size
  const mat=leather(i)
  m.group(x,y,z,0,()=>{
    m.box(0,h*.5,0,w,h,d,mat,.04,0,2)
    m.box(0,h*.743,d*.411,w*.978,h*.42,.045,mat,.014)
    trim(m,0,.025,0,w-.006,d-.006,.04,.003,mat)
    m.box(0,h*.529,d*.5+.009,.057,.036,.011,k.brass,.004)
    m.box(0,h*.548,d*.5+.017,.018,.021,.011,k.nickel,.003)
    for(const s of [-1,1]){
      const f=d*.269*s
      m.path([[-w*.273,h-.009,f],[-w*.226,h*1.263,f],[-w*.128,h*1.422,f],
        [0,h*1.451,f],[w*.128,h*1.422,f],[w*.226,h*1.263,f],[w*.273,h-.009,f]],.009,mat,false,18,6)
      for(const v of [-1,1])m.pipe([v*w*.273,h-.008,f],[v*w*.273,h+.014,f],.011,k.brass)
    }
  })
}
function loafer(m,x,y,z,i){
  for(const side of [-1,1]){
    m.group(x+side*.072,y,z,.08*side,()=>{
      m.box(0,.014,.002,.111,.026,.284,k.iron,.012)
      m.ball(0,.042,.029,.057,.041,.124,leather(i),0,12)
      m.ball(0,.052,-.075,.057,.054,.081,leather(i),0,10)
      m.ball(0,.081,-.076,.046,.03,.064,k.iron,0,10)
      m.box(0,.081,.031,.071,.007,.009,k.brass,.003)
    })
  }
}
function wardrobeSide(m,lights,sign){
  const center=18.785,face=-3.287*sign
  const span=5.541,dx=span/5
  m.group(center,0,face,sign===1?0:pi,()=>{
    m.box(0,1.451,-.295,span,2.832,.043,k.umber)
    m.box(0,.069,0,span,.126,.566,k.ebony,.008)
    for(const y of [.142,2.242,2.827])m.box(0,y,0,span,.051,.632,k.walnut,.006)
    for(const y of [.112,2.203,2.79])m.box(0,y,.212,span-.03,.012,.043,k.glow)
    for(let j=0;j<=5;j++){
      const a=dx*(j-2.5)
      m.box(a,1.474,0,.033,2.724,.632,k.walnut,.003)
      m.box(a,1.474,.317,.015,2.692,.006,k.brass)
    }
    for(let j=0;j<5;j++){
      const x=(j-2)*dx
      const serial=j+(sign===1?0:5)
      if(j===1||j===3){
        for(let i=0;i<2;i++)handbag(m,x+(i-.5)*.509,2.269,.031,serial+i,1.026+.106*i)
      }else{
        for(let i=0;i<2;i++){
          const mat=cloth(serial+i+1)
          m.box(x+(i-.5)*.483,2.419,.018,.429,.287,.469,mat,.021)
          m.box(x+(i-.5)*.483,2.552,.018,.443,.048,.482,mat,.011)
          m.box(x+(i-.5)*.483,2.403,.258,.093,.043,.014,k.brass,.004)
          m.box(x+(i-.5)*.483,2.403,.266,.078,.029,.003,k.cream)
        }
      }
      if(j%2===0){
        const long=j===2
        m.pipe([x-dx*.484,2.101,0],[x+dx*.484,2.101,0],.015,k.brass,.015,14)
        for(let i=0;i<8;i++)hanging(m,x+(i-3.5)*.118,serial*7+i,long)
        for(const s of [-1,1])loafer(m,x+s*.223,.168,.073,serial)
        for(let i=0;i<(long?1:3);i++){
          m.box(x,.401+i*.174,.035,dx-.046,.164,.548,k.teak,.005)
          m.box(x,.411+i*.174,.317,.279,.018,.024,k.brass,.005)
        }
      }else{
        for(let i=0;i<4;i++){
          const y=.151+i*.514
          if(i)m.box(x,y,0,dx-.036,.034,.612,k.walnut,.004)
          for(let k2=0;k2<2;k2++){
            const at=x+(k2-.5)*.482
            if(i===0)loafer(m,at,y+.017,.061,serial+k2)
            else if((i+k2+serial)%3===0)handbag(m,at,y+.017,.105,serial+i,k2?.921:1.026)
            else for(let t=0;t<(k2?4:3);t++){
              folded(m,at+.004*(t%2),y+.018+.071*t,.077,.365-t*.01,.338,.071,cloth(serial+t+i+k2),t*.013)
            }
          }
        }
      }
    }
  })
  // Under the wardrobe's mid glow strip (strip at z=-3.075*sign, y=2.203).
  for(const x of [17.31,20.18])lights.push([x,2.18,-3.02*sign,.586*1.58,1,.06])
}

function watch(m,x,y,z,angle,i){
  const mat=leather(i)
  m.group(x,y,z,angle,()=>{
    m.box(0,.006,0,.026,.012,.231,mat,.004)
    m.pipe([0,.008,0],[0,.024,0],.031,k.brass,.031,24)
    m.pipe([0,.024,0],[0,.025,0],.027,k.iron,.027,24)
    for(const a of [1.721,5.837])m.pipe([0,.026,0],[.023*Math.sin(a),.026,.023*Math.cos(a)],.0014,k.linen)
    m.box(0,.007,.106,.032,.016,.023,k.brass,.003)
    m.box(0,.015,.106,.027,.009,.016,k.iron,.002)
  })
}
function island(m,lights){
  const x=18.47
  m.box(x,.079,0,.893,.142,2.54,k.ebony,.014)
  m.box(x,.482,0,1.037,.713,2.648,k.umber,.023)
  for(const side of [-1,1])for(let i=-1;i<=1;i++)for(let j=0;j<3;j++){
    const z=i*.864,y=.246+.235*j
    m.box(x+side*.515,y,z,.041,.226,.854,k.walnut,.006)
    m.box(x+side*.543,y+.029,z,.026,.012,.217,k.brass,.004)
  }
  m.box(x,.873,0,1.099,.082,2.711,k.soap,.023)
  trim(m,x,.89,0,1.094,2.707,.045,.003,k.brass)
  // Recessed, lined watch and bracelet tray with separate metal inlays.
  m.box(x,.941,-.372,.641,.056,.823,k.ebony,.019)
  m.box(x,.973,-.372,.611,.016,.795,fabric('9d8469'),.008)
  for(let i=-1;i<=1;i++){
    m.box(x+.135*i,.986,-.39,.009,.029,.712,k.umber,.002)
    watch(m,x+i*.135+.062,.985,-.561,.021*i,i+1)
    band(m,x+i*.135+.067,.99,-.218,.043,.004,k.brass,24)
  }
  m.box(x,.99,-.348,.549,.029,.011,k.umber,.003)
  grasses(m,x-.08,.914,.416,.633)
  folded(m,x,.914,-1.066,.556,.317,.062,cloth(4),.047)
  folded(m,x,.976,-1.066,.481,.276,.051,cloth(3),-.017)
  handbag(m,x+.091,.914,.951,1,.916)
  // Oval suspended luminaire, canopy below the stone soffit.
  for(const z of [-.743,.743]){
    m.pipe([x,2.937,z],[x,2.193,z],.003,k.titanium)
    m.pipe([x,2.926,z],[x,2.952,z],.048,k.brass)
    // Under the oval glow ring: suspended downlight.
    lights.push([x,2.159,z,.478*1.58,1,.10])
  }
  m.turn(x,2.214,0,[[.928,-.028],[1,-.028],[1,.031],[.928,.031],[.928,-.028]],k.brass,72,.307,1.122)
  m.turn(x,2.182,0,[[.939,-.003],[.995,-.003],[.995,.004],[.939,.004]],k.glow,72,.307,1.122)
  for(const z of [-.743,.743])m.box(x,2.191,z,.471,.014,.014,k.brass)
}
function daybench(m){
  const x=16.725
  m.box(x,.432,0,.598,.153,1.867,k.linen,.072,0,4)
  m.box(x,.323,0,.598,.076,1.878,k.teak,.024)
  trim(m,x,.438,0,.601,1.871,.091,.003,k.ecru)
  for(const s of [-1,1]){
    m.box(x,.15,s*.791,.49,.29,.098,k.walnut,.021)
    m.box(x,.658,s*.788,.531,.348,.192,cloth(s===1?6:3),.082,[-s*.174,0,0],3)
  }
  m.box(x,.518,.087,.501,.032,.321,cloth(7),.016,.187)
}
export function dressing(m,lights){
  for(const side of [-1,1]){
    wardrobeSide(m,lights,side)
    const z=2.053*side
    m.box(21.451,1.377,z,.278,2.724,1.741,k.walnut,.009)
    m.box(21.289,1.381,z,.032,2.517,1.491,k.brass,.014)
    m.box(21.269,1.381,z,.015,2.442,1.431,k.mirror,.005)
    m.box(21.299,.309,z,.667,.613,1.733,k.umber,.009)
    m.box(21.286,.637,z,.687,.057,1.751,k.soap,.012)
    for(const s of [-1,1])m.box(21.264,1.594,z+s*.746,.021,1.833,.024,k.glow)
    for(let j=0;j<2;j++)handbag(m,21.109,.666,z+(j-.5)*.756,j+side+1,.82)
  }
  daybench(m)
  island(m,lights)
}
