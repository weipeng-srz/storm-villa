// Family 2 uses the finish IDs in interiorModel.js. The images carry
// encoded colour. Decode only after applying the calibrated atlas gains.
inline float roomBell(float x,float width){
    float v=x/width;
    return exp(-v*v);
}
inline float roomLuma(float3 c){return dot(c,float3(.29f,.61f,.10f));}

// The four atlas tiles have a generous gutter. Fold their coordinates but
// keep the original derivatives so the seam cannot select a coarser mip.
//
// The atlas is 1254 px across and one unit of q moves 0.486 of it, so the
// mapping is 609.4 texels per q unit. Measuring the derivative against that
// scale gives the internal-pixel footprint in texels: below one the texture
// is magnified, above one it is minified. The footprint, not the display
// scale, is what changes between the native, quality and balanced tiers.
inline float roomAtlasSpan(texture2d<float> image,float2 gx,float2 gy){
    return .486f*max(length(gx),length(gy))*float(image.get_width());
}
// The old fixed softness values are kept as a reserve: 0.486 is exact and
// 0.67 for the weave (id 2) is about +0.46 mip. Wood and stone add only a
// small minification reserve: a 1280x720 frame already sees 1.5x the
// footprint of native 1080p, and a .30 mip bias cut the lounge stone wall's
// detail by a third. The joint moire itself is fixed by the continuous
// gradient, so the reserve is only a far-field anti-shimmer (.10 wood / .02
// stone) and the first mip step waits until the surface is a few metres
// away; a magnified close-up still samples mip 0. No negative bias is used:
// the texture is never asked for detail finer than the pixel it will light.
inline float roomAtlasBias(uint id,float span){
    if(id==2u)return .46f;
    float minify=smoothstep(1.8f,3.8f,span);
    return (id==0u?.10f:.0f)*minify;
}
inline float3 roomAtlas(texture2d<float> image,uint id,float2 q,float2 gx,float2 gy){
    float2 origin=float2(id&1u,1u-(id>>1u))*.5f;
    float2 uv=origin+.007f+.486f*abs(2.f*fract(q*.5f)-1.f);
    float span=roomAtlasSpan(image,gx,gy);
    float scale=.486f*exp2(roomAtlasBias(id,span));
    return image.sample(clampFilter,uv,gradient2d(gx*scale,gy*scale)).rgb;
}
inline float3 roomAtlas(texture2d<float> image,uint id,float2 q){
    return roomAtlas(image,id,q,dfdx(q),dfdy(q));
}
// The canvas tint on a painting is a cosmetic overlay; it can fade early so
// the plate's lettering and paper border keep a single clean edge.
inline float roomDetail(float span){
    return 1.f-smoothstep(1.6f,3.5f,span);
}
// Stone fissures, wood grain normals and pores are real relief, not just a
// high-pass. Keep them until the footprint is far past the atlas scale
// (about 7-12 texels per pixel); fading them at 2-4 texels per pixel made a
// 1280x720 frame read as flat stone.
inline float roomBand(float span){
    return 1.f-smoothstep(7.0f,12.0f,span);
}

// Convert height measured in metres into a surface gradient. This follows
// the real UVs even on a rounded edge or the reverse face of a curtain.
inline float3 roomRelief(float3 p,float3 n,float height,float limit=.15f){
    float3 a=dfdx(p),b=dfdy(p),u=cross(b,n),v=cross(n,a);
    float det=dot(a,u);
    float3 slope=sign(det)*(dfdx(height)*u+dfdy(height)*v)/max(abs(det),1.e-11f);
    return safeUnit(n-clamp(slope,-limit,limit));
}
inline float2 roomPlane(float3 p,float3 n){
    float3 a=abs(n);
    return a.y>=max(a.x,a.z)?p.xz:(a.x>a.z?p.zy:p.xy);
}
inline float roomFibre(float2 uv,float2 pitch){
    float2 pass=1.f-smoothstep(float2(.11f),float2(.52f),fwidth(uv)*pitch);
    float2 yarn=cos(uv*pitch*tau)*pass;
    return .34f*yarn.x-.26f*yarn.y+.4f*yarn.x*yarn.y;
}
inline float roomCrumb(float2 uv,float scale){
    float span=max(length(dfdx(uv)),length(dfdy(uv)))*scale;
    return (noise2(uv*scale)-.5f)*(1.f-smoothstep(.19f,1.08f,span));
}
// Continuous 3D crumb for turned vessels. Blending the three projections
// follows a lathe profile without the crease that roomPlane makes where the
// dominant normal axis changes. Fades with the same metric footprint.
inline float roomCrumb3(float3 p,float3 n,float scale){
    float span=max(length(dfdx(p)),length(dfdy(p)))*scale;
    float3 w=powr(abs(n),float3(4.f));
    w/=max(1.e-4f,w.x+w.y+w.z);
    float value=w.x*noise2(p.zy*scale+float2(17.3f,5.1f))
               +w.y*noise2(p.xz*scale+float2(3.7f,29.4f))
               +w.z*noise2(p.xy*scale+float2(41.2f,11.8f));
    return (value-.5f)*(1.f-smoothstep(.19f,1.08f,span));
}

// The G-buffer stores one roughness. Project the grain lobe onto the
// viewing azimuth in the actual UV tangent frame, including curved seams.
// The signed divergence of the geometric normal distinguishes a compressed
// valley from a worn, convex edge. It is measured in inverse metres.
struct RoomGrain {
    float direction;
    float bend;
    float variance;
};
inline RoomGrain roomGrain(float3 p,float3 n,float2 uv,float3 eye){
    float3 dx=dfdx(p),dy=dfdy(p),nx=dfdx(n),ny=dfdy(n);
    float3 u=dx*dfdy(uv.y)-dy*dfdx(uv.y);
    u=safeUnit(u-n*dot(n,u));
    float3 v=safeUnit(eye-p);
    float along=dot(v,u),across=dot(v,cross(n,u));
    float3 a=cross(dy,n),b=cross(n,dx);
    float det=dot(dx,a);
    float bend=(dot(nx,a)+dot(ny,b))*sign(det)/max(abs(det),1.e-10f);
    float span=max(length(dx),length(dy));
    float variance=dot(nx,nx)+dot(ny,ny);
    // Tiny edge triangles and grazing quads can have derivatives far beyond
    // the sampling footprint. Do not turn these into dark silhouette lines.
    float valid=(1.f-smoothstep(.016f,.052f,span))*(1.f-smoothstep(.12f,.65f,variance));
    return {along*along-across*across,clamp(bend,-120.f,120.f)*valid,min(.12f,variance)};
}

// Broad mip levels can straddle a tile and pick up the colour of the next
// material. Reserve a fixed, mip-safe inset for the tighter fabric weave.
// The cap is shared by the base and neighbourhood filters, so the resolved
// height difference tends to zero as the fabric recedes.
inline float3 roomWeave(texture2d<float> image,float2 uv,float radius){
    float2 st=float2(.0625f,.0625f)+.375f*abs(2.f*fract(.5f*uv)-1.f);
    float2 dx=dfdx(uv),dy=dfdy(uv);
    float span=max(max(length(dx),length(dy)),.00001f);
    float scale=min(.516f*radius,.045f/span);
    return image.sample(clampFilter,st,gradient2d(dx*scale,dy*scale)).rgb;
}

// For wood and mineral surfaces keep the original atlas registration.
// Suppress the local height estimate if a coarser mip hits a tile edge.
inline float roomProfile(texture2d<float> image,uint tile,float2 st,float height){
    float2 origin=float2(tile&1u,1u-(tile>>1u))*.5f;
    float2 local=.007f+.486f*abs(2.f*fract(.5f*st)-1.f);
    float2 dx=dfdx(st)*1.944f,dy=dfdy(st)*1.944f;
    float2 margin=min(local,.5f-local);
    float span=max(max(length(dx),length(dy)),.001f);
    float valid=smoothstep(.85f,1.4f,min(margin.x,margin.y)/span);
    float3 low=image.sample(clampFilter,origin+local,gradient2d(dx,dy)).rgb;
    return (height-roomLuma(low))*valid;
}

// Local horizon angle of a recessed thread or open pore. Its projected
// visible solid angle is cos²(theta). Exposed peaks are left untouched.
inline float roomAperture(float slope){
    float t=clamp(slope,0.f,.54f);
    return 1.f/(1.f+t*t);
}

// The shade is illuminated from inside. The cylindrical fabric receives
// light in proportion to cos(theta) / distance². A folded hem doubles its
// optical depth. Both the camera and reflected rays use this linear radiance.
inline float3 roomEmitter(uint k,float2 st,float3 dye,float linen,float lamps){
    bool shade=k==14u;
    // Code 15 is the opal diffuser batch (pendant bowls and boxed strips).
    // Its UVs are a mix of turned 0..1 coordinates and metric box faces, so
    // the shade's axial/hem model describes neither the bowl nor the strip.
    // Emit a uniform opal radiance matched to the bright side of the shade
    // at 1.51*1.05*.72; reflections share this function and stay consistent.
    // A diffuser bulb is amber, not white: push the opal radiance warmer and
    // a little brighter so the lit rooms read as warm lamps at a distance.
    if(!shade)return linearize(dye)*float3(1.f,.97f,.90f)*(1.28f*lamps);
    float axial=shade?(st.y-.5f)*2.53f:st.y*1.52f;
    float incidence=rsqrt(1.f+axial*axial);
    float core=incidence*incidence*incidence;
    float hem=smoothstep(.005f,.065f,min(st.y,1.f-st.y));
    float woven=shade?clamp(1.f+.36f*(linen-.65f),.855f,1.13f):1.f;
    float transmission=(.21f+.84f*core)*woven*(.72f+.28f*hem);
    float3 source=linearize(dye);
    // A densely dyed shade absorbs more blue than the clear central opening.
    float3 scatter=core*float3(.042f,.139f,.104f)*(1.f-.48f*source);
    return (source+scatter)*float3(1.f,.97f,.90f)*(1.66f*lamps*transmission);
}

// Paintings carry fine lettering, signatures and pale paper borders. Sample
// at the measured footprint (mip 0 when magnified) and add only a small
// reserve once the print is strongly minified. There is no negative bias,
// so the upscaler's sharpening cannot double up into white edges, while
// the coarse reserve keeps thin dark strokes from sparkling on light paper.
inline float3 roomPainting(texture2d<float> atlas,float2 st,float fx,float2 gx,float2 gy){
    constexpr sampler artFilter(coord::normalized,address::clamp_to_edge,
        filter::linear,mip_filter::linear,lod_clamp(0.f,5.f));
    float4 rect=float4(museumPrints[uint(clamp(round(fx),0.f,22.f))]);
    float2 uv=(rect.xy+saturate(st)*rect.zw)/float2(6144.f,4608.f);
    float span=max(length(gx*rect.zw),length(gy*rect.zw));
    float lod=clamp(log2(max(span,1.e-5f))+.28f*smoothstep(1.4f,3.6f,span),0.f,5.f);
    return atlas.sample(artFilter,uv,level(lod)).rgb;
}

// Original animated film for the projection wall, in display colour space.
inline float3 roomFilm(float2 q,float t){
    float2 u=q*float2(2.1f,1.f);
    float plume=noise2(u*float2(3.2f,11.3f)-.004f*t)+.44f*noise2(u*float2(6.8f,39.f)-.00712f*t);
    float y=abs(q.y-.385f);
    float stroke=noise2(u*float2(64.f,224.f)+float2(.064f,.221f)*t);
    u.x+=smoothstep(0.f,.32f,.385f-q.y)*.043f*(stroke-.5f);
    float3 c=mix(float3(.976f,.61f,.366f),float3(.124f,.259f,.325f),smoothstep(.03f,.58f,y));
    c*=.61f+.46f*plume;
    float sun=length(u-float2(1.35f,.628f));
    c+=float3(.73f,.594f,.318f)*(1.f-smoothstep(.058f,.062f,sun)+.72f*exp(-sun*7.f));
    float side=saturate(abs(u.x-1.27f)*1.267f);
    for(int j=0;j<4;j++){
        float l=float(j);
        float peak=(.34f-.056f*l)*side*side+(.277f-.061f*l)*noise2(float2(u.x*2.91f,l*11.f))
            +.067f*noise2(float2(u.x*8.27f,7.23f*l+2.f))+.016f*noise2(float2(u.x*68.f,7.91f*l));
        float3 ink=mix(float3(.45f,.45f,.421f),float3(.018f,.085f,.121f),.32f+.21f*l);
        c=mix(c,ink+float3(.241f,.156f,.071f)*exp(-y*26.f),1.f-smoothstep(peak-.001f,peak+.001f,y+.025f*l));
    }
    if(q.y<.385f){
        float3 ocean=c*(.437f+.43f*stroke)+float3(.023f,.086f,.102f);
        ocean+=float3(.69f,.445f,.216f)*exp(-abs(u.x-1.35f)*13.f)*smoothstep(.38f,.77f,stroke);
        c=mix(ocean,float3(.309f,.521f,.569f),.138f*stroke);
    }
    return c*(.96f-.21f*dot(q-.5f,q-.5f));
}

inline void roomBath(thread Surface &s,float3 p,float t){
    // Basin geometry is centred at (17.05,14.835) in the ground-floor bay.
    float2 d=p.xz-float2(17.05f,14.835f);
    float2 uv=d/float2(.434f,.899f);
    float radius=length(uv);
    float2 ripple=d*float2(14.5f,12.f)+float2(.163f,-.12f)*t;
    float wave=.75f*noise2(ripple)+.25f*noise2(2.7f*ripple+float2(-.29f,.27f)*t);
    float age=fract(.326f*t);
    float travel=length(d-float2(.215f,.438f))-age*1.44f;
    float ring=roomBell(travel+.127f,.162f)*(1.f-smoothstep(.38f,1.f,age))*smoothstep(0.f,.043f,age);
    float edge=smoothstep(.91f,.995f,radius);
    float level=.0026f*wave+.00071f*sin(27.f*radius-1.05f*t)+.00078f*ring*cos(114.f*travel);
    s.normal=roomRelief(p,s.normal,level+.0021f*edge);
    float depth=1.f-smoothstep(.52f,1.013f,radius);
    float3 colour=mix(float3(.494f,.673f,.61f),float3(.118f,.34f,.339f),depth);
    float net=sin(17.f*uv.x+5.f*wave)+sin(35.f*uv.y-2.f*wave);
    colour*=.931f+.129f*wave+.055f*exp(-5.f*net*net);
    s.albedo=linearize(colour);
    s.rough=.046f+.026f*wave+.018f*ring;
    s.coat=.98f;
    s.transmission=.41f-.24f*depth;
}

inline void finishRoom(thread Surface &s,VertexOut i,constant Frame &f,texture2d<float> finishes,
                       texture2d<float> botany,texture2d<float> gallery){
    const uint k=i.code;
    float3 p=i.w,n=s.normal,dye=i.dye.rgb;
    float2 st=i.uv;
    float gloss=saturate(i.gloss),fx=i.fx.x,lamps=max(0.f,f.climate.w);
    float span=max(length(dfdx(n)),length(dfdy(n)));
    float facet=smoothstep(.04f,.39f,span);
    bool lounge=p.z>18.58f&&p.x<12.56f;
    bool court=p.z< -11.352f&&p.x<15.665f;
    // The open planted light well between the upper lounge and the gym has
    // no roof and catches rain. Its batch sits on the upper deck (floorY(1)
    // = 4.44), so the pan, gravel, platforms and west wall span y 3.26..7.47
    // in world space; y 3.2..7.5 selects that shaft and nothing on the
    // ground floor. It is the only family-2 area exposed to the weather.
    bool well=p.x>12.56f&&p.x<15.66f&&p.z>18.58f&&p.z<26.1f&&p.y>3.2f&&p.y<7.5f;
    float wetWell=well?saturate(f.weather.z):0.f;
    float floorY=lounge?3.7f:(p.y>4.3f?4.44f:.96f);
    float2 plane=roomPlane(p,n);
    float y=p.y-floorY;
    if(k==19u){
        s.metal=1.f;
        s.albedo=float3(.914f,.933f,.945f);
        s.rough=.023f;
        s.coat=.09f;
        return;
    }
    if(k==18u){
        s.albedo=float3(.037f,.038f,.04f);
        s.rough=.56f;
        s.emission=linearize(roomFilm(st,f.eye.w))*(1.12f*lamps);
        return;
    }
    if(k==17u){roomBath(s,p,f.eye.w);return;}
    if(k==6u){
        // Unscaled emitters are laptop pixels and tiny status indicators.
        float intensity=fx>0.f?2.70f*fx*fx:1.32f;
        s.emission=linearize(dye)*float3(1.f,.97f,.91f)*(intensity*lamps);
        s.albedo*=.086f;
        s.rough=fx>0.f?.4f:.16f;
        s.coat=fx>0.f?.08f:.55f;
        return;
    }
    if(k==14u||k==15u){
        float linen=k==14u?roomAtlas(finishes,2u,st*float2(2.64f,.77f)).g:.65f;
        s.emission=roomEmitter(k,st,dye,linen,lamps);
        if(k==14u&&fx>1.f){
            float wire=6.156f*sin((st.y-.5f)*2.98f);
            float px=max(.006f,fwidth(wire));
            s.emission*=1.f-.68f*(1.f-smoothstep(.001f,.063f+px,abs(fract(wire+.5f)-.5f)))*min(1.f,.082f/px);
        }
        s.albedo*=.18f;
        s.rough=k==14u?.788f-.125f*(linen-.65f):.41f;
        s.transmission=k==14u?.107f:.028f;
        if(k==14u)s.normal=roomRelief(p,n,linen*.00023f,.054f);
        return;
    }
    if(k==7u){
        // The canvas weave sits on the print at 1.7 atlas tiles per plate.
        // Its contrast and relief fade once the plate's footprint minifies
        // it, so the lettering and paper border keep a single clean edge.
        float3 cloth=roomAtlas(finishes,2u,st*1.7f);
        float plate=roomDetail(roomAtlasSpan(finishes,dfdx(st)*1.7f,dfdy(st)*1.7f));
        float3 pigment=roomPainting(gallery,st,fx,dfdx(st),dfdy(st));
        pigment=mix(float3(roomLuma(pigment)),pigment,1.14f);
        s.albedo=linearize(pigment*(.96f+.05f*cloth.g*plate));
        s.rough=.72f;
        s.normal=roomRelief(p,n,.00034f*cloth.g*plate);
        return;
    }
    if(k==8u){
        // Only the two original plant batches use atlas cutouts. The
        // garden wing has solid stems and blades with their own UVs.
        float3 leaf=dye;
        if(court||lounge){
            float4 tex=botany.sample(clampFilter,st);
            if(cutoutsEnabled && tex.a<.445f)discard_fragment();
            leaf*=tex.rgb;
        }
        float u=court||lounge?fract(st.x*4.f):st.x;
        float vein=roomBell(u-.5f,.019f);
        float ribs=roomFibre(float2(st.y+.24f*abs(u-.5f),u),float2(25.f,81.f));
        s.albedo=linearize(leaf*(.997f+.112f*vein+.066f*ribs));
        s.normal=roomRelief(p,n,.00051f*vein+.00013f*ribs);
        s.rough=.47f-.094f*gloss+.035f*ribs;
        s.coat=.18f;
        s.transmission=.092f;
        return;
    }
    if(k==4u){
        float brush=roomCrumb(plane*float2(.022f,1.f),940.f);
        float patina=roomCrumb(plane,28.f);
        s.albedo=linearize(dye*(1.f+.078f*brush+.041f*patina));
        s.metal=.96f;
        s.rough=clamp(.532f-.516f*gloss+.126f*brush+.046f*patina+.192f*facet,.075f,.62f);
        s.normal=roomRelief(p,n,brush*.000043f,.032f);
        s.coat=.07f;
        return;
    }
    if(k==5u){
        // Glazed turning. Pinholes follow the whole profile instead of the
        // dominant planes, so the normal stays continuous around a lathe.
        // They mostly roughen the glaze: the old 0.11 mm height at 376/m was
        // under-sampled at arm's length and broke the vase's reflection into
        // facets, while most of the glaze roughness was already in the lobe.
        float pinhole=roomCrumb3(p,n,214.f)+.42f*roomCrumb3(p,n,71.f);
        s.albedo*=1.f+.070f*pinhole;
        s.normal=roomRelief(p,n,pinhole*.000070f,.080f);
        s.rough=clamp(.440f-.414f*gloss+.05f*pinhole+.09f*facet,.06f,.48f);
        // Keep the glaze coat: the vase highlight was 10% dimmer when the
        // coat dropped with the old faceting fix. Smooth pinholes and the
        // narrower normal now do the anti-facet work on their own.
        s.coat=.26f+.66f*gloss;
        return;
    }
    if(k==11u){
        // Dried tea stains and actual tea/coffee share code 11. Their gloss
        // separates them: dry rings sit below .40, wet liquids at .48 and
        // above. A dry ring keeps matte micropores and no clearcoat; only a
        // real film earns the low roughness and high coat that read as wet.
        // fx.x<0 forces dry for a ring whose dye is already dark.
        float pores=roomCrumb(plane,21.f);
        float wet=fx<0.f?0.f:smoothstep(.38f,.46f,gloss);
        s.albedo*=1.f+.079f*pores*(1.f-.35f*wet);
        s.normal=roomRelief(p,n,pores*(.000018f+.000018f*wet));
        s.rough=clamp(mix(.60f,.30f-.36f*gloss,wet)+.054f*pores+.12f*facet,.05f,.70f);
        s.coat=.88f*wet*(1.f-.35f*max(0.f,pores));
        s.ao*=roomAperture(-(1.2f+.8f*wet)*pores);
        return;
    }
    if(k==12u){
        float pulp=roomCrumb(plane,826.f);
        s.albedo*=1.f+.061f*pulp;
        s.rough=clamp(.89f-.46f*gloss+.045f*pulp,.5f,.95f);
        s.normal=roomRelief(p,n,pulp*.000062f);
        return;
    }

    if(k==0u||k==16u){
        float3 wood=roomAtlas(finishes,0u,st);
        float woodDetail=roomBand(roomAtlasSpan(finishes,dfdx(st),dfdy(st)));
        float value=roomLuma(wood);
        wood=mix(wood,float3(value),lounge?.32f:.44f);
        bool natural=lounge||(court&&max(max(dye.x,dye.y),dye.z)==dye.z);
        // Non-lounge joinery was boosted toward blue (1.88/2.14/2.48), which
        // read grey beside the amber lamps. Lift red over blue instead so the
        // timber stays mahogany-warm at a distance.
        float3 grain=natural?wood:mix(float3(1.f),wood*float3(2.22f,2.06f,1.78f),.825f);
        float pores=roomCrumb(st*float2(.19f,1.f),794.f);
        // At grazing angles a simulated pore can cover several pixels. Stop
        // resolving the short fibres before they alias, retaining the cut.
        float fibre=942.f*st.y+3.1f*sin(8.f*st.x+17.f*st.y)+.71f*cos(112.f*st.y);
        float detail=cos(fibre)*(1.f-smoothstep(.82f,pi,fwidth(fibre)));
        grain*=1.f+.017f*detail+.039f*pores;
        bool soffit=n.y<-.64f && y>2.51f;
        if(k==0u && !soffit){
            // Keep the mahogany's long figure, temper the repeated stripes
            // around the mean of this atlas cut. The endgrain is still matte.
            float3 cut=mix(float3(.354f,.165f,.068f),float3(.210f),lounge?.32f:.44f);
            float3 centre=natural?cut:mix(float3(1.f),cut*float3(2.22f,2.06f,1.78f),.825f);
            grain=mix(grain,centre,.192f);
        }
        s.albedo=linearize(saturate(dye*grain));
        s.normal=roomRelief(p,n,.00084f*value+.000046f*detail+.000071f*pores);
        s.rough=clamp(.763f-.53f*gloss-.128f*(value-.38f)+.057f*pores+.021f*detail,.364f,.83f);
        s.coat=.015f+.17f*gloss;
        if(soffit){s.rough=max(.747f,s.rough);s.coat=.015f;}
        if(k==0u && !soffit){
            RoomGrain g=roomGrain(p,n,st,f.eye.xyz);
            float grainHeight=roomProfile(finishes,0u,st,value);
            // The grain normal and coat follow the resolved atlas detail;
            // far bands drop out instead of sharpening the mip chain.
            float channel=(grainHeight+.009f*detail+.029f*pores)*woodDetail;
            float polish=saturate(.034f*g.bend);
            s.normal=roomRelief(p,n,.00061f*value+.00113f*channel,.093f);
            s.rough=clamp(s.rough-.076f*g.direction-.26f*channel-.043f*polish+.55f*g.variance,.373f,.84f);
            s.coat*=clamp(1.f+.35f*polish+1.36f*channel,.62f,1.49f);
            s.ao*=roomAperture(-3.1f*channel);
        }
        if(k==16u){
            float d=y-fx,core=fx>3.f?.0077f:.0068f;
            float spread=length(float2(core,1.42f*fwidth(d)));
            float stripe=core/spread*roomBell(d,spread)*(1.f-smoothstep(.067f,.6f,abs(n.y)));
            s.emission=warmLED*(3.05f*lamps*stripe);
        }
        if(k==0u && wetWell>0.f){
            // Rain darkens and films the timber trim and smoked platform in
            // the well without touching any interior joinery.
            s.albedo*=mix(1.f,.80f+.08f*value,wetWell);
            s.rough=mix(s.rough,max(.16f,.20f+.10f*pores+.10f*facet),wetWell);
            s.coat=mix(s.coat,.42f+.18f*gloss,wetWell);
        }
        return;
    }
    if(k==2u||k==10u||k==13u){
        // Code 2 covers leather, linen and velvet. Leather keeps the gloss
        // band above .315. Velvet writes >1.25 in the spare channel fx.x
        // (linen stays in 0..1 as weave fineness), so it is recognised even
        // though its gloss sits below leather's.
        float raw=k==2u?fx:0.f;
        bool rug=k==13u,silk=k==10u,velvet=k==2u&&raw>1.25f;
        bool leather=k==2u&&!velvet&&gloss>.315f;
        float2 uv=st;
        if(court&&rug)uv=p.xz*float2(1.41f,1.91f);
        RoomGrain g=roomGrain(p,n,uv,f.eye.xyz);
        float edge=saturate(.029f*g.bend);
        float fold=saturate(-.021f*g.bend);
        float2 phase=uv+float2(.251f*p.z+.17f*p.y,.217f*p.x);
        if(velvet){
            // Short pile: no crosshatch. A broad, soft grazing edge plus a
            // high roughness separates suede from leather's narrow worn
            // highlight and linen's directional weave; the core stays matte
            // with no hard point glint.
            float3 view=safeUnit(f.eye.xyz-p);
            float graze=powr(1.f-saturate(dot(n,view)),3.f);
            float pile=roomCrumb(uv*float2(.87f,1.13f),7.6f);
            float nap=roomCrumb(uv*float2(.53f,1.21f),33.f);
            float fibre=roomFibre(uv*float2(.81f,1.19f),float2(182.f,238.f));
            // Suede reads as a dark pile with a lighter grazing edge.
            float3 colour=float3(.80f)+.075f*pile+.036f*nap+.024f*fibre;
            colour*=1.f+.22f*graze+.05f*graze*pile;
            s.albedo=linearize(saturate(dye*colour));
            s.rough=clamp(.845f-.06f*gloss-.10f*nap-.05f*fibre+.09f*g.variance-.10f*graze,.66f,.96f);
            s.normal=roomRelief(p,n,.00086f*pile+.00016f*fibre,.072f);
            s.coat=.012f;
            s.ao*=roomAperture(.34f*nap-.28f*fibre);
            return;
        }
        if(leather){
            // Preserve the batch's calibrated dye. Hides have pores and
            // stretched grain at the bolster radius, no textile crosshatch.
            float3 base=lounge||court?float3(.858f,.834f,.804f):float3(.96f,.905f,.82f);
            float hide=roomCrumb(phase*float2(.58f,1.36f),7.3f);
            float grain=roomCrumb(phase*float2(.61f,1.29f),46.f);
            float pebble=roomCrumb(uv+.009f*grain,176.f)+.29f*roomCrumb(uv,376.f);
            // The rounded bolster picks up a broad sheen. Fine grain
            // breaks it up without a hard glint on the silhouette.
            // Gloss carries local wear (contact patches and convex edges):
            // the same polish that catches bevels also lifts flat contact
            // areas, while untouched hide stays matte.
            float wear=saturate((gloss-.33f)/.13f);
            float polish=saturate(edge*(.52f+.87f*hide+.32f*grain)+.42f*wear);
            s.albedo=linearize(dye*base*(1.f+.059f*hide+.038f*grain+.045f*pebble));
            s.rough=clamp(.446f-.067f*polish-.043f*g.direction-.132f*hide-.053f*grain
                +.065f*pebble+.065f*fold+.82f*g.variance,.354f,.63f);
            s.normal=roomRelief(p,n,.00118f*hide+.00028f*grain+.000099f*pebble,.076f);
            s.coat=.128f+.083f*polish+.033f*grain+.04f*wear;
            s.ao*=roomAperture(.38f*fold-.42f*grain-.46f*pebble);
            return;
        }
        // Cloth uses the spare finish channel for weave fineness. Prewashed
        // sheets have finer threads than upholstery at the same metric UVs.
        float fine=silk?.59f:(rug?0.f:saturate(fx));
        float nap=roomCrumb(phase*float2(.51f,1.23f),8.1f);
        float slub=roomCrumb(phase*float2(.31f,1.33f),43.f);
        float2 weaveUV=uv*(rug?2.03f:2.93f+1.36f*fine)+float2(.022f,-.012f)*nap;
        float3 cloth=roomWeave(finishes,weaveUV,1.f);
        float3 wide=roomWeave(finishes,weaveUV,4.f);
        float ridge=roomLuma(cloth-wide);
        // Limit contrast around the measured central 75% of the linen tile.
        // Keep broad variations while redistributing fine detail to gloss.
        cloth=mix(wide,cloth,rug?.68f:.57f-(silk?.24f:.195f)*fine);
        cloth=mix(cloth,float3(.734f,.650f,.556f),rug?.17f:.27f+(silk?.32f:.238f)*fine);
        float3 colour=lounge||court?mix(cloth,float3(.803f,.758f,.676f),.26f):
            mix(float3(1.f),cloth*float3(1.42f,1.38f,1.22f),.59f);
        float pile=roomFibre(uv,rug?float2(174.f,263.f):float2(390.f,513.f));
        float fleck=roomCrumb(uv,512.f);
        float yarn=(.4f*ridge+.034f*pile+.024f*fleck+.051f*slub)*(1.f-(silk?.35f:.25f)*fine);
        // A small view-dependent warp/weft shift, in step with the rough
        // term below, lets linen read as directional in grayscale.
        colour*=1.f+.027f*pile+.036f*fleck+.057f*nap
            +.026f*g.direction*(1.f-rug)*(1.f-.6f*fine);
        if(rug&&lounge){
            float2 inset=float2(2.189f,1.645f)-abs(p.xz-float2(3.207f,22.13f));
            float d=min(inset.x,inset.y),px=max(.0013f,fwidth(d));
            colour*=.94f+.06f*cos(18.f*st.y)+.25f*(1.f-smoothstep(.01f-px,.01f+px,abs(d)));
        }else if(rug&&court){
            float d=min(.5f-abs(st.x-.5f),.5f-abs(st.y-.5f)),px=max(.0004f,fwidth(d));
            float line=1.f-smoothstep(.002f-px,.002f+px,abs(d-.027f));
            float band=1.f-smoothstep(.013f-px,.013f+px,abs(d-.047f));
            colour*=.91f+.18f*line+.13f*band+.036f*cos(p.z*43.f);
        }
        s.albedo=linearize(saturate(dye*colour));
        float brushed=g.direction*(silk?.113f:(rug?.071f:.085f+.115f*fine*nap))+.084f*nap+.052f*slub;
        s.rough=clamp((rug?.922f:(silk?.712f:.841f-.113f*fine))-.17f*gloss-brushed
            -.046f*edge+.069f*fold+.43f*g.variance-.28f*yarn,.575f,.98f);
        float loft=rug?.00306f:(silk?.00116f:.0021f-.00065f*fine);
        s.normal=roomRelief(p,n,cloth.g*.00031f+loft*(yarn+.22f*nap),rug?.143f:.114f);
        s.ao*=roomAperture((silk?.216f:(rug?.405f:.477f))*fold-(rug?4.7f:3.8f)*yarn);
        s.transmission=silk?.167f-.066f*fold:0.f;
        return;
    }

    // Travertine, split rock, ground slabs. Break up identical slab veins
    // with an independent grain origin per tile, keeping gradients stable.
    if(k==1u||k==3u||k==9u){
        bool rock=k==1u,flooring=k==9u;
        float2 uv=st;
        float2 gx=dfdx(uv),gy=dfdy(uv);
        float seam=0.f,tint=1.f;
        if(flooring){
            float2 cell=plane/(lounge?float2(1.22f,.909f):float2(1.24f,1.01f));
            float2 tile=floor(cell),edge=min(fract(cell),1.f-fract(cell));
            float2 px=max(fwidth(cell),float2(.00008f));
            float2 groove=saturate((.00136f+px*.5f-edge)/px)*min(1.f,.00272f/px);
            seam=max(groove.x,groove.y);
            tint=.925f+.103f*hash21(tile);
            // Each slab gets its own vein origin. Keep that hash jump out of
            // the mip choice: dfdx(uv) used to jump a whole hash step on the
            // pixel row crossing a joint and picked a random coarse mip there
            // (the joint moire). The continuous cell gradient is what the
            // footprint actually is.
            float2 scaled=float2(.67f,.65f);
            gx=dfdx(cell)*scaled;gy=dfdy(cell)*scaled;
            uv=cell*scaled+hash22(tile+41.f);
        }
        float mineralSpan=roomAtlasSpan(finishes,gx,gy);
        float relDetail=roomBand(mineralSpan);
        float3 mineral=roomAtlas(finishes,rock?1u:3u,uv,gx,gy);
        float value=roomLuma(mineral),pores=roomCrumb(plane,326.f);
        // Honing fills the open holes in the cut but leaves long veins.
        // Dry honed stone is matte: its micropores stay in the roughness and
        // almost all of the clearcoat is gone. A real water film (light well
        // below) is added on top, so dry stone and wet film never share the
        // same roughness response.
        float honed=k==3u?smoothstep(.285f,.52f,gloss):0.f;
        mineral=mix(mineral,float3(.633f,.562f,.488f),.28f*honed);
        mineral=mix(mineral,float3(value),.26f);
        float3 gain=rock?float3(2.52f,2.43f,2.24f):float3(1.40f,1.36f,1.20f);
        if(!lounge)mineral=mix(float3(1.f),mineral*gain,.825f);
        s.albedo=linearize(saturate(dye*mineral*tint*(1.f-.36f*seam+.055f*pores)));
        // Dry honed stone sits a hair warmer/brighter than the raw cut; this
        // restores the table's diffuse floor while the coat and roughness
        // keep the wet-film highlight off.
        s.albedo*=1.f+.094f*honed;
        // Mask the vein height into the joint so the tile-origin jump cannot
        // tilt the normal on the one pixel that crosses it; the groove keeps
        // its own profile.
        float height=value*(rock?.0047f:(flooring?.00121f:.00182f))*(1.f-seam)-.00077f*seam;
        s.normal=roomRelief(p,n,height+(rock?.00038f:.000119f)*pores,rock?.24f:.126f);
        s.rough=clamp((rock?.904f:.624f)-gloss*.66f+.093f*pores+.18f*seam-.094f*(value-.54f)
            +.10f*honed,.159f,.97f);
        s.ao*=1.f-.17f*seam;
        if(flooring)s.rough=max(.437f+.1f*pores+.04f*seam,s.rough);
        s.coat=rock?.012f:(flooring?.13f:.042f+.27f*gloss)*(1.f-seam);
        // Dry honed stone keeps a little warm sheen: the earlier coat cut
        // (.86) plus the raised roughness left the coffee table with no
        // highlight (p95 -19%); this keeps the patch off while restoring
        // some of the broad lamp reflection.
        s.coat*=1.f-.86f*honed;
        if(!flooring){
            RoomGrain g=roomGrain(p,n,uv,f.eye.xyz);
            float fissure=roomProfile(finishes,rock?1u:3u,uv,value);
            // Dry honed stone keeps the full vein relief: the raised dry
            // roughness and lower coat soften its micro-shading, so a small
            // amplitude lift keeps the travertine figure readable at 720p.
            float relief=(fissure*(1.f+.28f*honed)+.051f*pores)*relDetail;
            float depth=height+(rock?.0039f:.00263f)*relief;
            s.normal=roomRelief(p,n,depth*(1.f-.68f*honed),rock?.224f:.13f-.073f*honed);
            // Spread sub-pixel highlights on the rounded edge where
            // neighbouring normals cover a much larger solid angle.
            float variance=.61f*g.variance+.072f*honed*facet;
            s.rough=clamp(s.rough+honed*(.08f-.054f*pores)-(rock?.224f:.376f-.19f*honed)*relief
                -.024f*g.direction+variance,.19f+.30f*honed,.96f);
            s.coat*=1.f-.30f*honed;
            s.ao*=roomAperture(-(rock?3.52f:2.46f)*relief);
        }
        // Retained wetness in the open well is a real film: it fills the
        // pores, darkens the stone and replaces the matte dry response with
        // a smooth coat. All other rooms stay dry.
        float wet=wetWell;
        if(wet>0.f){
            s.albedo*=mix(1.f,.72f+.10f*value,wet);
            float filmRough=max(.075f,.09f+.13f*facet+.09f*seam+.05f*pores);
            s.rough=mix(s.rough,filmRough,wet);
            s.coat=mix(s.coat,.78f*(1.f-.30f*seam),wet);
            s.ao*=mix(1.f,.88f,wet);
        }
    }
}
