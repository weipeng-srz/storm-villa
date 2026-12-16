// A laminated pane with a weak solar-control coating on the exterior.
// Sum the internal returns, then trace one ray at the weighted position
// of the front and first rear reflections.
struct PaneOptics {
    float3 reflection;
    float3 transmission;
    float rearFraction;
    float cosGlass;
};
constant float paneThickness=.012f;
constant float glassIndex=1.52f;
inline float paneFresnel(float ci,float ct,float index){
    float s=(ci-index*ct)/(ci+index*ct);
    float p=(index*ci-ct)/(index*ci+ct);
    return .5f*(s*s+p*p);
}
inline PaneOptics paneOptics(float ci,float wet,bool outside){
    ci=saturate(ci);
    wet=saturate(wet);
    float sin2=1.f-ci*ci;
    float ct=sqrt(1.f-sin2/(glassIndex*glassIndex));
    float bare=paneFresnel(ci,ct,glassIndex);
    float outer=bare+.026f*(1.f-bare);
    if(wet>0.f){
        float cw=sqrt(1.f-sin2/(1.333f*1.333f));
        float water=paneFresnel(ci,cw,1.333f);
        float contact=paneFresnel(cw,ct,glassIndex/1.333f);
        float film=water+(1.f-water)*(1.f-water)*contact/(1.f-water*contact);
        outer=mix(outer,film+.014f*(1.f-film),wet);
    }
    // A partially absorbing solar coating can return more light to the
    // garden than to the room. Only the exterior sees its first return.
    // Its through coefficient is the same in either direction, and the
    // cavity still sees the inner face. Oblique sky and foliage gain
    // contrast without also brightening the room-side lamp reflections.
    float coating=(.043f+.042f*sin2)*(1.f-outer)*(1.f-outer)*(1.f-.36f*wet);
    float surface=outer+coating;
    float front=outside?surface:bare,back=outside?bare:outer;
    float3 path=exp(-float3(5.9f,2.3f,1.85f)*(paneThickness/ct));
    float3 gain=1.f/(1.f-bare*outer*path*path);
    float3 rear=(1.f-front)*(1.f-front)*back*path*path*gain;
    return {front+rear,(1.f-bare)*(1.f-surface)*path*gain,rear.g/(front+rear.g),ct};
}

// A reflected strip, lamp or bright interior patch can be far brighter
// than the sky, foliage or room surface it crosses. The room side mirrors
// the lit interior (niche, print, shades): limit that upper range so a
// warm patch no longer washes over the ridge, while walls, curtains and
// furniture stay. The garden side mirrors the cloud deck, tree crowns
// and the rooms across the terrace: keep that image and trim only true
// emitters (terrace posts, lit strips). Near-normal views keep more of
// the emitter than grazing ones, and damp panes diffuse it.
inline float3 paneReflection(float3 radiance,float ci,float damp,bool outside){
    float flux=dot(radiance,float3(.2126f,.7152f,.0722f));
    float head=smoothstep(.10f,.80f,ci);
    // Garden-side image gain below the emitter knee: restores the reflected
    // sky/trees/rooms without touching the transmitted room.
    float boost=outside?mix(1.45f,1.f,smoothstep(.85f,1.25f,flux)):1.f;
    float spread=outside?.85f*head+.35f:6.0f*head+1.2f;
    float knee=outside?1.05f:.50f;
    float over=max(0.f,flux-knee);
    return radiance*boost/(1.f+spread*over*over);
}

// A reflected shelf strip, cove or downlight can cover much less than one
// pixel: its energy passes under the flux knee above and still draws a
// bright warm line across the view. Cap the emitter's own linear radiance
// softly; the coverage/width integration (stripe, tap.x) and the pane
// reflectance still set the energy and its view dependence.
inline float3 paneEmitter(float3 radiance){
    float l=dot(radiance,float3(.2126f,.7152f,.0722f));
    if(l<=0.f)return radiance;
    float knee=.08f,soft=.07f;
    float over=max(0.f,l-knee);
    float capped=knee+soft*over/(soft+over);
    return radiance*(capped/l);
}

// Material evaluation for a secondary hit. Ray kernels have no screen
// derivatives. Approximate the footprint in world units and always choose
// an explicit mip before sampling a finish or a painting.
inline float3 reflectedBoard(texture2d<float> boards,uint tile,float2 xy,float lod){
    float2 origin=float2(tile&1u,1u-(tile>>1u))*.5f;
    float2 uv=origin+.007f+.486f*abs(2.f*fract(xy*.5f)-1.f);
    return boards.sample(clampFilter,uv,level(lod)).rgb;
}
inline float3 reflectedStone(texture2d<float> slate,float2 uv,float2 size,float lod){
    float2 coord=uv/size;
    coord.x+=.5f*fmod(abs(floor(coord.y)),2.f);
    float2 count=float2(4,5),seed=hash22(floor(coord)+float2(87.53,41.7));
    float2 orientation=2.f*step(.5f,fract(seed*14.9f))-1.f;
    float2 st=(floor(seed*count)+.5f+(fract(coord)-.5f)*orientation*float2(.923,.907))/count;
    return slate.sample(clampFilter,st,level(min(lod,4.f))).rgb;
}
// Legacy gap test, kept so a partial merge still compiles. Light's
// reflectedHitGap supersedes it and adds age tears, rim safety and the
// family-5 canopy openings through the shared Botany helpers.
inline bool reflectedGap(MeshVertex a,float2 st,float3 local,thread const Horizon &env){
    uint k=a.dye.x;
    if(a.family==4){
        if(k<=3 && a.aux.w==0){
            float2 uv=floraUV(st,k,float(a.dye.y)/255.f,0);
            return env.foliage.sample(clampFilter,uv,level(1)).a<.386f;
        }
        if(k==5){
            float seed=float(a.dye.y)/255.f,r=2.f*abs(st.x-.5f);
            float phase=st.y*(8.f+seed*4.f)-r*.86f+seed*37.f+.193f*step(.5f,st.x);
            float d=abs(fract(phase)-.5f),scar=fract(37.f*seed+floor(phase)*.632f);
            float2 gap=float2((r-.44f-.067f*scar)*7.3f,(d-.02f)*4.25f);
            return (st.y>.18f && st.y<.84f && scar>.44f && dot(gap,gap)<1.f) ||
                (r>.28f+.23f*scar && d<(.018f+.10f*r)*smoothstep(.1f,.28f,st.y) && scar>.22f);
        }
    }else if(a.family==2 && a.code==8 && local.x<15.665f && (local.z< -11.352f || (local.x<12.56f && local.z>18.58f))){
        return env.foliage.sample(clampFilter,st,level(1)).a<.445f;
    }
    return false;
}
// Legacy single-sample leaf colour (no wet cuticle, old constants). Kept
// for partial merges; Light.secondary calls reflectedLeafWet below.
inline float3 reflectedLeaf(MeshVertex a,float4 dye,float2 st,float lod,thread const Horizon &env){
    uint k=a.dye.r;
    float seed=dye.y,age=dye.z;
    float r=abs(st.x-.5f)*2.f,t=st.y;
    float3 pigment;
    if(a.family==5){
        if(dye.x>.74f) pigment=mix(float3(.114,.264,.196),float3(.278,.396,.198),seed);
        else pigment=dye.x>.294f?float3(.25,.213,.157):float3(.127,.194,.128);
        return linearize(pigment)*(.45f+.55f*dye.z);
    }else if(k==6 && a.aux.w>=4){
        pigment=mix(float3(.137,.307,.193),float3(.34,.448,.128),seed);
        pigment=mix(pigment,float3(.449,.551,.208),.76f*(1.f-smoothstep(.04f,.53f,age)));
        pigment*=.792f+.25f*t+.17f*noise2(st*float2(3.5,2.4)+seed*16.f);
        pigment+=float3(.14,.11,.048)*exp(-r*13.f);
    }else if(k<8 || k==17){
        float2 uv=floraUV(st,k,seed,a.aux.w);
        float3 base=env.foliage.sample(clampFilter,uv,level(min(5.5f,lod+.8f))).rgb;
        pigment=mix(base,base.g*float3(.587,.971,.58),.218f);
        pigment*=mix(float3(1.26,1.14,.99),float3(.87,.919,.841),smoothstep(.06f,.55f,age));
        pigment*=mix(float3(.65,.987,1.14),float3(1.184,.946,.864),seed);
        float rib=exp(-r*(56.f+22.f*t));
        float vein=cos((t*(15.f+12.f*seed)-r*(.71f+.42f*r)+seed*29.3f)*tau);
        float mottling=noise2(st*float2(8.17,12.3)+seed*23.87f);
        float detail=1.f-smoothstep(1.25f,4.7f,lod);
        pigment*=.836f+.196f*mix(.5f,mottling,detail)+.032f*vein*detail;
        pigment+=float3(.084,.115,.058)*rib*detail;
        if(a.aux.w==2) pigment=mix(pigment,pigment.g*float3(.66,1.07,.59),.56f);
        pigment=mix(pigment,pigment.g*float3(.89,.61,.24),
                    smoothstep(.815f,1.f,age)*smoothstep(.29f,1.f,t+.28f*r));
    }else if(k==8 || k==9 || k==16){
        float grain=noise2(st*float2(17,45)+seed);
        pigment=mix(float3(.158,.127,.091),float3(.375,.291,.212),seed)*(.78f+.39f*grain);
    }else if(k==10 || k==11){
        pigment=mix(float3(.176,.341,.123),float3(.416,.315,.121),age*.62f);
    }else if(k==12){
        pigment=mix(float3(.999,.487,.094),float3(.963,.883,.768),smoothstep(.05f,.55f,t+.21f*r));
    }else if(k==14) pigment=float3(.91,.771,.372);
    else pigment=mix(float3(.73,.076,.059),float3(.964,.542,.091),t*(k==15?1.f:.13f));
    float absorption=k<=7||k==17?.56f:1.f;
    return linearize(saturate(pigment))*mix(.37f,.96f,dye.a)*absorption;
}
// Material evaluation for a reflected leaf or canopy hit. Openings are
// tested by the callers through floraLeafGap / floraGroveGap (see
// Light.metal reflectedHitGap) so raster and rays share one definition.
// `lower` is the face identity (0 front, 1 back, .35 rim) and `stable` the
// undeformed canopy position, both interpolated by the ray kernel.
inline float4 reflectedLeafWet(MeshVertex a,float4 dye,float2 st,float lod,
        float lower,float3 stable,float3 n,float3 rayDir,float3 hitPoint,
        thread const Horizon &env,constant Frame &f){
    uint k=a.dye.r;
    float seed=dye.y,age=dye.z;
    float r=abs(st.x-.5f)*2.f,t=st.y;
    float wet=floraWetness(f);
    float3 pigment;
    float damage=0.f;
    if(a.family==5u){
        // Crowns keep the same rest-space mottle as floraGrove; the wet
        // cuticle darkens the albedo here and drives the glint in
        // Light.secondary.
        float patch=floraMottle(stable*5.74f+seed*6.1f);
        if(dye.x>.74f){
            float3 tint=mix(float3(.124f,.271f,.174f),float3(.292f,.416f,.184f),seed);
            tint*=mix(float3(.853f,.844f,.897f),float3(1.086f,1.143f,.971f),
                      floraMottle(stable*1.92f+seed*17.f));
            pigment=linearize(tint*(.561f+patch*.89f));
            pigment*=mix(.42f,.94f,dye.a);
        }else if(dye.x>.294f) pigment=linearize(float3(.266f,.227f,.174f)*(.743f+.47f*patch))*.62f;
        else pigment=linearize(float3(.091f,.144f,.105f)*(.417f+.978f*patch))*.72f;
        pigment*=1.f-.17f*wet;
        return float4(pigment,0.f);
    }
    if(k==6 && a.aux.w>=4){
        pigment=mix(float3(.137f,.307f,.193f),float3(.34f,.448f,.128f),seed);
        pigment=mix(pigment,float3(.449f,.551f,.208f),.76f*(1.f-smoothstep(.04f,.53f,age)));
        pigment*=.792f+.25f*t+.17f*noise2(st*float2(3.5f,2.4f)+seed*16.f);
        pigment+=float3(.14f,.11f,.048f)*exp(-r*13.f);
        damage=smoothstep(.652f,.997f,age);
    }else if(k<8 || k==17){
        float2 uv=floraUV(st,k,seed,a.aux.w);
        float3 base=env.foliage.sample(clampFilter,uv,level(min(5.5f,lod+.8f))).rgb;
        // Same grading as the raster blade, then the detail terms that do
        // not need screen derivatives. The old constants drifted from
        // Botany.metal and made reflected leaves a different colour.
        pigment=floraSpecimenTint(k,base,seed,age);
        float rib=exp(-r*(56.f+22.f*t));
        float vein=cos((t*(15.f+12.f*seed)-r*(.71f+.42f*r)+seed*29.3f)*tau);
        float mottling=noise2(st*float2(8.17f,12.3f)+seed*23.87f);
        float detail=1.f-smoothstep(1.25f,4.7f,lod);
        pigment*=.836f+.196f*mix(.5f,mottling,detail)+.032f*vein*detail;
        pigment+=float3(.084f,.115f,.058f)*rib*detail;
        float ph=k==5u?t*(8.f+seed*4.f)-r*.86f+seed*37.f
                      :t*mix(17.f,39.f,seed)-r*(.51f+.87f*seed)+seed*37.f;
        float scar=fract(37.f*seed+floor(ph)*.632f);
        pigment=mix(pigment,pigment.g*float3(.662f,.972f,.598f),lower*.47f);
        damage=smoothstep(.818f,1.f,age+.035f*scar)*smoothstep(.21f,1.f,t+.29f*r);
        pigment=mix(pigment,pigment.g*float3(.818f,.62f,.272f),damage);
        float rim=(a.aux.w==3u)?1.f:0.f;
        float sap=(k==1u?1.f:(k==5u?.48f:(k==6u?.26f:.34f)))*(1.f-damage)*(1.f-rim);
        float firstFlush=1.f-smoothstep(.052f,.313f,age);
        float worn=smoothstep(.652f,.997f,age);
        float warm=saturate(.19f+.45f*seed+.28f*lower+.16f*firstFlush+.10f*(1.f-worn));
        pigment*=1.f+sap*mix(float3(.004f,.016f,-.167f),float3(.112f,-.008f,-.416f),warm);
        pigment=pigment*(1.f+lower*.103f)+rim*float3(.042f,.062f,.018f);
    }else if(k==8 || k==9 || k==16){
        pigment=mix(float3(.158f,.127f,.091f),float3(.375f,.291f,.212f),seed)*(.78f+.39f*noise2(st*float2(17,45)+seed));
    }else if(k==10 || k==11){
        pigment=mix(float3(.176f,.341f,.123f),float3(.416f,.315f,.121f),age*.62f);
    }else if(k==12){
        pigment=mix(float3(.999f,.487f,.094f),float3(.963f,.883f,.768f),smoothstep(.05f,.55f,t+.21f*r));
    }else if(k==14) pigment=float3(.91f,.771f,.372f);
    else pigment=mix(float3(.73f,.076f,.059f),float3(.964f,.542f,.091f),t*(k==15?1.f:.13f));
    bool leaf=a.family==4u && (k<=7u || k==17u);
    float sheen=0.f;
    if(leaf){
        // Mirror floraCuticle's single water absorption and cuticle gain, so
        // a reflected blade is not brighter and drier than the same blade
        // seen directly. The film coverage follows the 064 wet model with
        // the pore/individual terms averaged out.
        float basal=1.f-smoothstep(0.f,.723f,t);
        float worn=smoothstep(.652f,.997f,age);
        float rain=floraWetness(f);
        float rim=(a.aux.w==3u)?1.f:0.f;
        float exposed=smoothstep(.19f,.876f,dye.a);
        float catchment=smoothstep(-.31f,.85f,dot(-safeUnit(floraFall(f)),n));
        float windward=smoothstep(-.55f,.75f,-dot(n.xz,f.weather.xy));
        float weather=saturate(.105f+.46f*exposed+.43f*windward+.14f*catchment);
        float filmShare=saturate(.33f+.25f*catchment+.24f*exposed+.21f*windward+.11f);
        float cover=rain*weather*filmShare*(1.f-.42f*lower-.16f*rim)
                   *(1.f-.60f*(k==6u?worn:damage));
        // Mirror the raster cuticle's weather-side gate (064 QA-L-04): the
        // film pigment and water absorption follow `side`, so a reflected
        // blade keeps the same exposed/lee separation as the main view.
        float side=smoothstep(.28f,.94f,weather);
        // Mirror floraCuticle's final-target retune (Round50 A03): slightly
        // less absorption and the same G-forward, B-cut cuticle tint.
        // Build17 calibration (a03 v2): same relaxed side gate and
        // red-forward / blue-down cuticle tint as floraCuticle.
        // A/B (broadBlade): reflected palms keep the b21 shading; broad
        // blades take v4 (+ optional B55), matching floraCuticle.
        float broadBlade=step(.5f,abs(float(a.dye.x)-6.f));
        float absorption=(.58f*rain+.42f*cover)*(.195f+.084f*basal+.037f*worn)
                        *mix(mix(1.03f,1.00f,broadBlade),mix(.96f,.94f,broadBlade),side);
        float interlayer=smoothstep(.27f,.96f,dye.a);
        pigment*=(.748f+.252f*dye.a)*(1.f-absorption)
                *mix(float3(1.12f,1.09f,.65f),float3(1.12f,1.09f,.55f),broadBlade)
                *mix(1.f,.816f+.184f*interlayer,rain)
                *mix(mix(.95f,.99f,broadBlade),mix(1.07f,1.12f,broadBlade),side);
        // The same water-film sheen the raster cuticle adds on the weather
        // side. Here the reflected ray defines the view and mirror, and the
        // leaf's distance to the real eye keeps the near falloff identical.
        // Palms are excluded exactly as in floraCuticle (broadBlade).
        if(broadBlade>.5f){
            float3 viewW=safeUnit(-rayDir);
            float3 mirror=safeUnit(reflect(-viewW,n));
            float skyUp=saturate(.5f+.5f*mirror.y);
            float cloud=powr(saturate(dot(mirror,breakDirection)),4.f);
            float grazing=powr(saturate(1.f-dot(n,viewW)),3.f);
            float closeW=1.f-smoothstep(4.5f,9.5f,distance(f.eye.xyz,hitPoint));
            sheen=cover*side*(.62f*windward+.38f*exposed)*(1.f-.55f*lower)
                 *(.034f*skyUp*skyUp+.28f*cloud+.22f*grazing)*(.2f+.8f*closeW);
        }
    }
    // One reflection sample has no screen derivatives; retain the baked
    // exposure approximation and the fixed leaf absorption of the old path.
    float occlusion=mix(.37f,.96f,dye.a)*(leaf?.56f:1.f);
    return float4(linearize(saturate(pigment))*occlusion,sheen);
}
// The ray at a mirror point and the ray from the real eye define a local
// tangent plane. Reflect the camera's pixel basis about it; this also works
// on a small facet of a moving ripple. Never substitute a screen-space line
// for a ray blocked by a frame, curtain or another part of the room.
inline void reflectedCove(thread float3 &color,thread float3 &add,uint k,float fx,
        float3 w,float3 n,float3 origin,float3 direction,constant Frame &f){
    bool upper=w.y>5.f;
    float ceiling=upper?7.3985f:3.9185f;
    float y=w.y-ceiling;
    if(y<-.18f || y>.0517f || origin.y>=ceiling || direction.y<=0.f)return;
    bool lamp=k==6u && abs(fx-.98f)<.001f && y>=-.0002f && y<=.0292f;
    if(!lamp && k!=0u && k!=3u)return;
    float2 lo,hi;
    if(!coveRoom(w.xz,upper,lo,hi))return;
    float2 inset=min(w.xz-lo,hi-w.xz);
    bool panel=abs(n.y)>.999f && (abs(y)<.0002f || abs(y-.0515f)<.0002f);
    bool2 axial=abs(n.xz)>.999f;
    bool wall=any(axial&(abs(inset)<.0002f));
    bool lip=y>=-.0002f && any(axial&(abs(inset-.295f)<.0002f));
    if(!(lamp||panel||wall||lip) || min(inset.x,inset.y)>1.2f)return;

    float3 incident=origin-f.eye.xyz;
    float reach=length(incident);
    incident/=max(.0001f,reach);
    float3 mirror=safeUnit(incident-direction);
    float3 eye=origin-direction*reach;
    float3 ray=direction/max(.01f,dot(incident,f.gaze.xyz));
    float3 dx=reflect(f.invViewProj[0].xyz,mirror)*(2.f*f.viewport.z);
    float3 dy=reflect(f.invViewProj[1].xyz,mirror)*(2.f*f.viewport.w);
    float h=ceiling-eye.y;
    // The near header clips the front strip seen from below the soffit.
    bool garden=lo.x>15.6f;
    float2 west=garden && eye.x<lo.x?float2(.063f,.0235f):float2(0.f);
    float2 front=!garden && !upper && eye.z>hi.y?float2(.078f,.0105f):float2(0.f);
    float2 a=coveRun(eye,ray,dx.xy,dy.xy,float2(lo.x,hi.x),float2(lo.y,hi.y),h,w.x,lamp,west);
    float2 b=coveRun(eye.zyx,ray.zyx,dx.zy,dy.zy,float2(lo.y,hi.y),float2(lo.x,hi.x),h,w.z,lamp,front);
    float2 tap=a.x*a.y>b.x*b.y?a:b;
    if(tap.y<=0.f)return;
    float3 dye=linearize(float3(255.f,191.f,112.f)/255.f);
    color=mix(color,dye*.086f,tap.x*tap.y);
    add=mix(add,dye*(2.45f*.98f*.98f*f.climate.w*tap.x),tap.y);
}

// The powder-coated metal and gasket have a much wider specular lobe than
// the clear pane. A single perfect reflection sample would join a strip
// across the two finishes. Test the ray origin on the actual frame banks.
inline float frameLampCoverage(float3 p,float3 w,float width){
    bool deck=p.y>=.95f && p.y<=4.03f;
    bool suite=p.y>=4.42f && p.y<=7.51f;
    bool bay=(deck||suite) && abs(p.x-15.665f)<.084f && p.z>=-11.54f && p.z<26.11f;
    bool terrace=abs(p.z-18.6f)<.113f && p.x>=.46f && p.x<12.1f && p.y>3.69f && p.y<7.24f;
    bool court=(deck||suite) && abs(p.z+11.352f)<.099f && p.x>=2.42f && p.x<15.16f;
    bool gym=suite && abs(p.z-26.02f)<.09f && p.x>15.6f && p.x<23.6f;
    if(!(bay||terrace||court||gym))return 1.f;
    // Same satin roughness and angular scale as frontMaterial / illuminate.
    // Convolve across the narrow axis; the long axis stays continuous.
    float spread=.443f*.393f*.393f;
    float3 path=w-p;
    return width*rsqrt(width*width+spread*spread*dot(path,path));
}

inline float3 reflectedInterior(float3 color,uint k,float2 st,float3 w,float3 n,float fx,float gloss,
        float lod,thread float3 &add,constant Frame &f,thread const Horizon &env,
        float3 origin,float3 direction,bool throughPane=false,bool fromPool=false){
    bool lounge=w.z>18.58f&&w.x<12.56f;
    bool court=w.z< -11.352f&&w.x<15.665f;
    float floorY=lounge?3.7f:(w.y>4.3f?4.44f:.96f);
    if(k==7u){
        float4 rect=float4(museumPrints[uint(clamp(round(fx),0.f,22.f))]);
        float2 uv=(rect.xy+saturate(st)*rect.zw)/float2(6144.f,4608.f);
        return linearize(env.gallery.sample(clampFilter,uv,level(min(5.f,lod))).rgb);
    }
    if(k==6u){
        add=color*(fx>0.f?2.45f*fx*fx:1.18f)*f.climate.w;
        color*=.086f;
        if(throughPane || fromPool)reflectedCove(color,add,k,fx,w,n,origin,direction,f);
        else add*=frameLampCoverage(origin,w,abs(fx-.98f)<.001f?.034f:.078f);
        if(throughPane || fromPool)add=paneEmitter(add);
        return color;
    }
    if(k==14u||k==15u){
        float linen=k==14u?reflectedBoard(env.boards,2,st*float2(2.64f,.77f),lod+.55f).g:.65f;
        add=roomEmitter(k,st,displaySRGB(color),linen,f.climate.w);
        return color*.18f;
    }
    if(k==0u||k==16u){
        float3 wood=reflectedBoard(env.boards,0,st,lod);
        wood=mix(wood,float3(roomLuma(wood)),lounge?.32f:.44f);
        if(!lounge && !(court && max(max(color.r,color.g),color.b)==color.b))
            wood=mix(float3(1),wood*float3(1.88,2.14,2.48),.825f);
        color*=linearize(wood);
        if(k==16 && abs(n.y)<.6f){
            // Match the emitting strip in finishRoom. The secondary ray's
            // mip estimate uses 963 texels/m, so invert it for the footprint.
            float core=fx>3.f?.0077f:.0068f;
            float spread=length(float2(core,1.42f*exp2(lod)/963.f));
            float stripe=roomBell(w.y-floorY-fx,spread)*(core/spread);
            add=warmLED*f.climate.w*(2.86f*stripe*(1.f-smoothstep(.067f,.6f,abs(n.y))));
        }
    }else if(k==1 || k==3 || k==9){
        float2 uv=st;
        if(k==9){
            float2 cell=roomPlane(w,n)/(lounge?float2(1.22,.909):float2(1.24,1.01));
            uv=cell*float2(.67,.65)+hash22(floor(cell)+41.f);
        }
        float3 rock=reflectedBoard(env.boards,k==1?1:3,uv,lod);
        rock=mix(rock,float3(roomLuma(rock)),.31f);
        if(!lounge)rock=mix(float3(1),rock*(k==1?float3(2.47):float3(1.24,1.36,1.48)),.825f);
        color*=linearize(rock);
    }else if(k==2 || k==10 || k==13){
        float3 cloth=reflectedBoard(env.boards,2,st,lod+.55f);
        float3 woven=lounge||court?mix(cloth,float3(.803,.758,.676),.26f):
                     mix(float3(1),cloth*float3(1.25,1.37,1.48),.59f);
        if(k==2 && gloss>.315f)woven=mix(woven,float3(.91),.67f);
        color*=linearize(woven);
    }else if(k==8 && (lounge||court)){
        color*=linearize(env.foliage.sample(clampFilter,st,level(lod)).rgb);
    }else if(k==18){
        add=linearize(roomFilm(st,f.eye.w))*(1.12f*f.climate.w);
        color=float3(.037f,.038f,.04f);
    }else if(k==19 || k==4) color*=.21f;
    if(throughPane || fromPool){
        if(k==0u || k==3u)reflectedCove(color,add,k,fx,w,n,origin,direction,f);
        add=paneEmitter(add);
    }else if(k==16u)add*=frameLampCoverage(origin,w,fx>3.f?.0154f:.0136f);
    return min(color,1.f);
}
