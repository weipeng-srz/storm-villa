// Dimensions are in metres. Integrate the mortar over a pixel before
// changing the surface response. A distant joint should lose contrast,
// not grow in width until the whole landing is dark.
inline float2 stoneLine(float2 d,float2 pixel,float halfWidth){
    float2 a=max(.00024f,pixel);
    return saturate((min(d+.5f*a,halfWidth)-max(d-.5f*a,-halfWidth))/a);
}

// Opposing bevel normals cancel as the joint falls inside one pixel.
// Its projected colour and roughness still use the full line integral.
inline float2 stoneLip(float2 distance,float2 pixel,float2 bevel){
    return bevel*saturate(2.f*distance/max(.00024f,pixel));
}
inline float pavingDetail(float2 pixel){
    return 1.f-smoothstep(.003f,.021f,max(pixel.x,pixel.y));
}

// The slate image already contains a 4 x 5 grid. Select the interior of
// one stone for each physical tile. Derivatives must come from the metric
// coordinates before the per-tile map jumps to another part of the atlas.
struct SlateFace { float3 color; float2 slope; float height; };
inline SlateFace cutSlate(texture2d<float> atlas,float2 cell,float2 pitch,float2 id){
    constexpr sampler sampleStone(coord::normalized,address::clamp_to_edge,
                                  filter::linear,mip_filter::linear,max_anisotropy(4));
    float2 count=float2(4,5);
    float2 seed=hash22(id+float2(87.53,41.7));
    float2 orientation=2.f*step(.5f,fract(seed*14.9f))-1.f;
    float2 block=floor(seed*count);
    float2 crop=fract(seed.yx*31.73f);
    float2 usable=.744f+.168f*crop;
    float2 origin=.044f+(.912f-usable)*fract(seed*69.5f);
    float2 st=(block+origin+(.5f+(fract(pitch)-.5f)*orientation)*usable)/count;
    float2 dx=dfdx(cell)*usable/count,dy=dfdy(cell)*usable/count;
    gradient2d grad(dx*orientation,dy*orientation);
    float3 rgb=atlas.sample(sampleStone,st,grad).rgb;
    float2 stepUV=max(1.f/float2(atlas.get_width(),atlas.get_height()),max(abs(dx),abs(dy)));
    stepUV=min(stepUV,(block+.968f)/count-st);
    float u=atlas.sample(sampleStone,st+float2(stepUV.x,0),grad).g;
    float v=atlas.sample(sampleStone,st+float2(0,stepUV.y),grad).g;
    float2 relief=(rgb.g-float2(u,v))*orientation;
    return {rgb,relief,.5f*rgb.g+.25f*(u+v)};
}

// Project the overhangs along the prevailing storm direction. A wetting
// front is broader and responds more slowly than the rain shadow. Keep
// it in world space so walking indoors never dries the courtyard.
inline float rainOnStone(float3 p,constant Frame &f){
    float moisture=saturate(f.weather.z);
    if(moisture<=0.f || p.y>7.84f)return moisture;
    float2 wind=.272f*f.climate.y*f.weather.xy;
    float2 high=p.xz-wind*max(0.f,7.84f-p.y);
    float north=p.z+10.06f;
    float east=14.88f-p.x;
    float south=max(17.18f-p.z,p.x-12.67f);
    float edge=min(north,min(east,south));
    // The upper floor projects another 47 cm over the court. Account
    // for both its windward return and the exposed left-hand bay.
    float upper=max(4.06f-high.x,high.y+9.59f);
    float terrace=max(17.18f-high.y,high.x-12.67f);
    float open=min(edge,min(upper,terrace));
    float drift=clamp(min(north-wind.y*1.7f,east+wind.x*1.3f),edge,edge+.27f);
    float exposure=smoothstep(-.42f,.26f,open+.32f*(drift-edge));
    float damp=smoothstep(-1.13f,-.15f,edge);
    // The gym light well between the upper lounge and the gym is open to
    // the sky: its slate bed and gravel pan wet past z=18.6. The lounge and
    // gym shadows inside it still come from `open` above.
    float well=smoothstep(12.58f,12.76f,p.x)*(1.f-smoothstep(15.42f,15.56f,p.x))*
               smoothstep(18.66f,18.84f,p.z)*(1.f-smoothstep(25.98f,26.12f,p.z));
    float outside=max(smoothstep(-11.35f,-11.12f,p.z)*(1.f-smoothstep(15.42f,15.66f,p.x))*
                  (1.f-smoothstep(18.32f,18.60f,p.z)),well);
    // Exposed, raised stone sheds its film at the estate rate. Sheltered
    // shoulders, gutters and damp edges lag behind, so the paving does not
    // dry as one sheet after the rain stops.
    float lag=(1.f-moisture)*damp*.5f*(1.f-.35f*exposure);
    float retained=min(1.f,moisture+lag);
    return retained*outside*mix(.028f+.122f*damp,1.f,exposure);
}

// Drainage slots on the predicted drip lines of the court and terrace
// eaves (hydroAtlas.drains): the exposed lower court eave feeds x<4.32 at
// z=-9.902, the upper rain-court eave feeds x>4.30 at z=-9.375, and the
// terrace eave feeds z=16.927. Splashes and crowns read the same field as
// the water level so rings cannot vanish inside a gutter.
inline float pavingDrainDistance(float2 xz){
    return max(.42f-xz.x,min(
        min(max(abs(xz.y+9.902f),xz.x-4.32f),
            max(abs(xz.y+9.375f),max(4.30f-xz.x,xz.x-15.42f))),
        max(abs(xz.y-16.927f),xz.x-12.16f)));
}
inline float pavingDrain(float2 xz){
    return 1.f-smoothstep(.022f,.068f,pavingDrainDistance(xz));
}
// Water level relative to the average cut. Crown splashes use this
// coarse field too, without any fragment derivatives or texture taps.
inline float pavingDepth(float2 xz,float wetness,float resolved){
    float broad=noise2(xz*1.095f+float2(52,13));
    float mid=noise2(xz*4.39f+float2(2.4,71));
    float grain=noise2(float2(xz.x*.83f+xz.y*.558f,xz.y*.83f-xz.x*.558f)*9.64f+17.2f);
    // Shallow shoulders lead into the threshold slots. Water collects
    // beside the slots and recedes immediately over each drain.
    float drain=pavingDrainDistance(xz);
    float shoulder=smoothstep(.022f,.09f,drain)*(1.f-smoothstep(.108f,.36f,drain));
    float hollow=.438f*broad+.354f*mid+.208f*mix(.5f,grain,resolved)+shoulder*(.046f+.033f*mid)
                 -.129f*pavingDrain(xz);
    // As the estate dries the water table falls further on the crowns than
    // in the hollows and gutters, so exposed stone loses its film first and
    // the low spots keep their reflection longer. Nothing runs uphill; only
    // the local fall of the level is slowed where the hollow holds water.
    float hold=saturate(.36f+.9f*hollow);
    float level=.792f-.278f*wetness*(1.f-.55f*(1.f-wetness)*hold);
    return hollow-level;
}
inline float pavingFill(float depth,float wetness){
    float filled=smoothstep(-.131f,.137f,depth);
    return (.026f+.974f*filled)*smoothstep(.15f,.74f,wetness);
}
inline float pavingBasin(float2 xz,float wetness){
    // A gutter is running water even where its shallow crown would read
    // dry, so the splash film stays continuous along the drain.
    return max(pavingFill(pavingDepth(xz,wetness,1.f),wetness),
               .85f*pavingDrain(xz)*smoothstep(.15f,.74f,wetness));
}

// Both tilt components come from the derivative of a single smooth
// height field. Four lattice values suffice for the moving rain film.
inline float2 pavingSlope(float2 p){
    float2 c=floor(p),r=fract(p);
    float2 t=r*r*(3.f-2.f*r);
    float a=hash21(c),b=hash21(c+float2(1,0));
    float d=hash21(c+float2(0,1)),e=hash21(c+1.f);
    return 6.f*r*(1.f-r)*float2(mix(a-b,d-e,t.y),mix(a-d,b-e,t.x));
}

// Unwrap each flight into a continuous sheet. The same rivulet reaches
// the nose, drops down the riser and continues on the following stone.
// Return film coverage and the signed slopes across / along the stream.
inline float3 stepRunoff(float3 p,bool top,bool court,float index,float supply,constant Frame &f){
    float run=court?.34333333f:.21619048f;
    float rise=court?.16f:.17619048f;
    float dir=court?-1.f:1.f;
    float fromNose=top?dir*(p.z-(court?-2.92f:8.96f))-run*(index-1.f):p.y-rise*index;
    float path=(index-1.f)*(run+rise)+rise+fromNose;
    float across=6.13f*p.x;
    float2 variation=hash22(float2(floor(across),court?1.f:9.f));
    float lane=.18f+.64f*variation.x+.057f*sin(path*8.7f+variation.y*39.f);
    float d=fract(across)-lane;
    float pixel=max(.0001f,fwidth(across));
    float width=(.024f+.035f*variation.y)*(top?1.22f:.89f);
    float inv=rsqrt(width*width+.17f*pixel*pixel);
    float transverse=d*inv;
    float shape=exp(-transverse*transverse)*width*inv;
    float clock=f.eye.w*(.43f+.32f*variation.y)+variation.x;
    float phase=fract(1.26f*path+clock);
    float pulse=smoothstep(.013f,.12f,phase)*(1.f-smoothstep(.24f,.81f,phase));
    float streak=shape*(.27f+.73f*pulse)*smoothstep(.08f,.61f,variation.y);
    float lip=1.f-smoothstep(0.f,.052f,abs(fromNose));
    float film=supply*(streak+.34f*lip*(.37f+.63f*pulse));
    float longitudinal=top?dir:1.f;
    return float3(saturate(film),supply*transverse*streak*.14f,
                  longitudinal*film*(.018f*sin(tau*phase)-.023f*lip));
}
inline float2 stoneRunoff(float2 uv,float wet,constant Frame &f){
    float2 a=uv*float2(11.4,1.35);
    float2 h=hash22(floor(a.x)+float2(11.6,-35.74));
    float phase=fract(a.y+h.y+f.eye.w*(.29f+.64f*h.x));
    float track=.28f+.44f*h.y+.028f*sin(a.y*13.2f+h.x*19.f)+.011f*sin(uv.y*61.f);
    float dx=fract(a.x)-track;
    float width=.02f+.024f*h.x;
    float pixel=max(.002f,fwidth(a.x));
    float pulse=smoothstep(.05f,.132f,phase)*(1.f-smoothstep(.18f,.89f,phase));
    float body=exp(-dx*dx/(width*width+.17f*pixel*pixel));
    float supply=wet*smoothstep(.08f,.62f,wet)*saturate(.19f*wet+.81f*f.climate.x);
    float flow=body*supply*pulse*width/(width+.21f*pixel)*smoothstep(.19f,.61f,h.y);
    return float2(flow,dx*flow/max(.02f,width));
}

// The garden posts have tall cylindrical diffusers. Resolve their long
// specular lobe on rain-covered paving, using the actual incident light
// after shadow testing. The width is angular, so the streak follows the
// viewer and breaks up with the film normal and the mortar.
inline float terraceGlint(float3 n,float3 v,float3 l,float range,float rough,float coat){
    float3 reflected=reflect(-v,n);
    float aligned=dot(reflected.xz,l.xz);
    // Even a thin capillary film scatters the post light. Its roughness
    // broadens that highlight before the water forms a specular sheet.
    float gate=smoothstep(.16f,.63f,aligned)*smoothstep(.002f,.022f,coat);
    float footprint=1.f/(.16f+range);
    float crossTrack=reflected.x*l.z-reflected.z*l.x;
    // Incident light already includes inverse-square attenuation and
    // visibility. Spread its energy over a wider angle on damp rock.
    float blur=smoothstep(.106f,.445f,rough);
    float nv=saturate(dot(n,v)),nl=saturate(dot(n,l));
    float film=coat*(1.f-.63f*blur);
    float2 grazing=1.f-float2(nl,nv);
    float2 rim=grazing*grazing;
    rim*=rim*grazing;
    // Return part of the near-normal lobe to grazing incidence. Only
    // connected water and wet joints carry the longer Fresnel tail.
    float oblique=1.f-smoothstep(.29f,.67f,nv);
    float strength=1.54f+2.32f*film;
    float normalizer=max(1.f,.707f+.74f*rim.y*strength);
    float distribution=mix(1.f,(.707f+rim.x*strength)/normalizer,oblique);
    float bank=smoothstep(.000046f,.00032f,dot(n.xz,n.xz));
    float width=1.f+oblique*(.83f*smoothstep(.32f,.81f,nl)+film*(.46f*bank-.22f));
    // The opal diffuser stands above the flagstones. Beyond the point
    // mirror the reflected ray leaves the stone lower than the lamp, so
    // the near/mid streak only gets a small widening and keeps the energy
    // of the reference; the far end — where the point mirror has already
    // dropped the post — is carried by a separate shallow tail that the
    // flagstone lean breaks into small separate glints toward the viewer.
    float dy=reflected.y-l.y;
    float widen=smoothstep(.06f,.26f,dy);
    // Restore the near/mid post energy that the first build13 pass removed
    // (lamp foot fell from 9.75% to 6.83%). The stretched lobe carries the
    // foot and mid rows back to about four-fifths of the earlier streak,
    // without the 2.5x gain that over-brightened them before. Amplitudes
    // are scaled for the a08 warm-light path (+28% path lamps): a19 alone
    // uses mix(4.75,1.60) and far 1.60; together use these lower values.
    float stretch=smoothstep(.07f,.235f,dy);
    float2 q=float2(crossTrack,.68f*dy)/
             float2(width*(.016f+.032f*blur+.027f*footprint)*(1.f+.45f*widen),
                    .19f+.09f*blur+.081f*footprint);
    float lobe=1.f/(1.f+dot(q,q));
    // Far tail. The previous lean gate keyed on dot(n.xz,l.xz) was zero on
    // the viewer side of the mirror, so rows 520+ stayed dark. Break the
    // tail with a deterministic per-flag ripple pick instead, so separate
    // glints appear toward the leaf edge instead of one continuous column.
    // The aligned gate fades to zero just past the point mirror (rows
    // 520+), and it also multiplied the far term, so the tail stayed at
    // 0.00% even after the pick fix. Give the far tail its own looser
    // gate, and let the pick vary with cross-track, along-track and range
    // so it cannot collapse to a constant over one flagstone.
    float beyond=smoothstep(.018f,.15f,aligned)*smoothstep(.002f,.022f,coat);
    float tail=smoothstep(.19f,.25f,dy);
    float2 qf=float2(crossTrack,.56f*dy)/
              float2(width*(.016f+.032f*blur+.027f*footprint)*(1.f+.10f*widen),
                     .42f+.09f*blur+.081f*footprint);
    float far=1.f/(1.f+dot(qf,qf));
    float pick=fract(dot(n.xz,float2(23.7f,19.1f))+range*1.73f+dy*9.3f+crossTrack*4.1f);
    float breakUp=smoothstep(.34f,.54f,pick);
    float factor=mix(2.60f,.85f,blur)*(distribution/width);
    return factor*(gate*lobe*lobe*(1.f+1.30f*stretch)+2.60f*far*far*tail*breakUp*beyond);
}

inline void deckMaterial(thread Surface &s,VertexOut i,constant Frame &f,texture2d<float> slate){
    float3 n=s.normal;
    float2 uv=faceUV(n,i.w);
    bool top=n.y>.72f, stair=abs(i.fx.x)>.5f;
    float2 size=float2(.94,.618);
    float2 anchor=float2(0);
    // On a stair one stone spans the tread, ending at the nosing.
    if(stair){
        bool court=i.fx.x<0.f;
        size=float2(court?1.01f:1.0875f,top?(court?.3433333f:.2161905f):(court?.16f:.1761905f));
        anchor=float2(court?4.03f:.95f,top?i.fx.z:i.fx.y);
    }
    float2 cell=(uv-anchor)/size;
    float2 pixel=fwidth(uv);
    float detail=pavingDetail(pixel);
    float row=floor(cell.y);
    float2 pitch=cell;
    if(!stair)pitch.x+=.5f*fmod(abs(row),2.f);
    float2 id=floor(pitch)+float2(0,i.fx.x*11.f);
    float2 side=fract(pitch)-.5f;
    float2 distance=(.5f-abs(side))*size;
    float2 grout=stoneLine(distance,pixel,.0023f);
    float2 bevel=stoneLine(distance,pixel,.0068f)-grout;
    float seam=max(grout.x,grout.y);
    float trim=max(bevel.x,bevel.y);
    SlateFace stone=cutSlate(slate,cell,pitch,id);
    float quarry=hash21(id+65.81f);
    // The same atlas carries encoded colour and a relief signal. Decode
    // only the colour. Keep the cut and water level in the original units.
    float3 raw=linearize(stone.color);
    float value=dot(raw,float3(.2126,.7152,.0722));
    float3 albedo=mix(raw,value,.46f)*float3(.896,.913,.945)*(.884f+.232f*quarry);
    float water=rainOnStone(i.w,f);
    float wet=water,film=0.f;
    // 0 = exposed joint, 1 = groove submerged by a filling puddle.
    float fill=1.f;
    float supply=water*saturate(.18f*water+.82f*f.climate.x);
    float3 streams=stair?stepRunoff(i.w,top,i.fx.x<0.f,abs(i.fx.x),supply,f):float3(0);
    float2 slope=0.f;
    if(top){
        // Each flag is bedded at a slightly different pitch. The same
        // tilt controls where its relief breaks through the water and
        // how far the reflected image shifts across the exposed stone.
        float2 tilt=hash22(id+8.7f)-.5f;
        float ridge=.177f*dot(tilt,side)+.065f*(quarry-.5f)
                   +.213f*clamp(stone.height-.31f,-.11f,.14f);
        float resolved=1.f-smoothstep(.025f,.109f,max(pixel.x,pixel.y));
        float basin=pavingFill(pavingDepth(uv,water,resolved)-ridge,water);
        // A filled gutter keeps film and coat along its length.
        basin=max(basin,.85f*pavingDrain(uv)*smoothstep(.2f,.7f,water));
        // The tread drains down its forward edge. Narrow capillary
        // channels stay smooth along wet joints, even between puddles.
        float2 channel=stoneLine(distance,pixel,.011f);
        float along=channel.x>channel.y?uv.y:uv.x;
        float travel=channel.x>channel.y?f.door.w:f.door.z;
        float bead=.64f+.36f*sin(25.f*along-3.71f*travel);
        float joint=max(channel.x,channel.y)*supply*bead;
        // A groove only holds standing capillary water once the stone is
        // nearly filled; a deeper puddle submerges it. An exposed joint
        // therefore opens a dark break in the mirror image, while water
        // covering the seam keeps the reflection continuous across it.
        fill=smoothstep(.30f,.80f,basin);
        float jointFilm=joint*(.22f+.78f*fill);
        film=water*(stair?.254f+.55f*basin:.16f+.81f*basin);
        film=mix(film,.956f,saturate(.83f*jointFilm+streams.x));
        wet=water*(.831f+.169f*basin);
        // Capillary water darkens the grain before it covers the high
        // points. Only a connected film carries a sharp reflection.
        float connected=smoothstep(.176f,.454f,film+(stair?.18f*water:0.f));
        s.coat=mix(.017f*water,film,connected);
        s.coat*=1.f-.58f*seam*(1.f-fill);
        float2 sheet=pavingSlope((uv-.031f*f.door.zw)*float2(5.31,7.76));
        float ripple=s.coat*(.012f*supply+(.005f+.006f*f.weather.w)*f.climate.y);
        slope=sheet*(ripple*resolved)-tilt*(.014f*(1.f-.84f*film));
        slope+=sign(side)*stoneLip(distance,pixel,channel)*(.019f*joint);
        s.rough=.604f-(.034f+.137f*connected)*wet-.278f*s.coat+
                (.051f*(quarry-.5f)+.101f*(stone.height-.31f))*(1.f-.74f*film)
                +.039f*s.coat*(1.f-resolved);
    }else{
        float2 flow=stair?float2(0):stoneRunoff(uv,water,f);
        wet*=.74f;
        film=saturate(wet*.34f+.65f*flow.x+.71f*streams.x);
        s.coat=film;
        slope.x+=flow.y*.071f;
        s.rough=.613f-.285f*wet-.279f*film;
    }
    // Once a texture feature spans less than a pixel, its tilt contributes
    // to roughness. A continuous film also buries the stone relief.
    float relief=(1.f-.87f*film)*mix(.56f,top?.183f:.274f,wet);
    slope+=streams.yz+stone.slope*relief*mix(.18f,1.f,detail);
    slope+=sign(side)*stoneLip(distance,pixel,bevel)*(.213f-.186f*film)*mix(.26f,1.f,detail);
    s.normal=tangentNormal(n,i.w,uv,slope);
    s.albedo=albedo*(1.f-.244f*wet-.079f*film-.161f*streams.x)*mix(1.f,.279f,seam);
    s.ao=.985f*(1.f-.28f*seam);
    s.rough=clamp(s.rough+.027f*relief*(1.f-detail)+.048f*trim+(.168f-.139f*film)*seam
                  +.22f*seam*(1.f-fill),.123f,.786f);
}

// The rolled lip is always wet, even after rainfall stops. The upper few
// centimetres of the glass show the moving sheet over the seven panes.
inline void weirMaterial(thread Surface &s,VertexOut i,constant Frame &f){
    float3 n=s.normal;
    float lane=(i.w.x+.49f*i.w.z)*.8979903f;
    float along=(i.w.z-.49f*i.w.x)*.8979903f;
    float2 uv=float2(along,abs(n.y)>.58f?lane:i.w.y);
    float clock=f.eye.w;
    float flow=noise2(float2(along*28.f,uv.y*5.7f+.91f*clock));
    float beads=noise2(float2(along*103.f,uv.y*17.f+clock*2.71f));
    float ridge=exp(-120.f*abs(lane+.061f));
    float2 slope=float2(flow-.5f,beads-.5f)*float2(.093,.062);
    s.normal=tangentNormal(n,i.w,uv,slope);
    s.albedo=float3(.032,.103,.124)*(.66f+.61f*flow)+float3(.041,.091,.109)*ridge;
    s.rough=.083f+.044f*beads;
    s.coat=1.f;
}

inline void frontMaterial(thread Surface &s,VertexOut i,constant Frame &f,texture2d<float> finishes,texture2d<float> slate){
    float3 n=s.normal;
    float2 uv=faceUV(n,i.w);
    uint k=i.code;
    if(i.family==3u){
        float2 size=float2(.746,.294);
        float2 cell=uv/size;
        float row=floor(cell.y);
        float2 pitch=cell+float2(.5f*fmod(abs(row),2.f),0);
        float2 pixel=fwidth(uv);
        float2 side=fract(pitch)-.5f;
        float2 d=(.5f-abs(side))*size;
        float2 joint=stoneLine(d,pixel,.0028f);
        float2 bevel=stoneLine(d,pixel,.008f)-joint;
        float seam=max(joint.x,joint.y);
        SlateFace rock=cutSlate(slate,cell,pitch,floor(pitch));
        float wet=rainOnStone(i.w,f);
        float2 flow=stoneRunoff(uv,wet*(1.f-saturate(n.y)),f);
        float resolved=pavingDetail(pixel);
        float2 slope=rock.slope*mix(.8f,.48f,wet)+sign(side)*stoneLip(d,pixel,bevel)*.28f;
        slope=slope*mix(.29f,1.f,resolved)+float2(.093f*flow.y,0);
        s.normal=tangentNormal(n,i.w,uv,slope);
        s.albedo=linearize(rock.color)*float3(.651,.632,.614)*
                 (1.f-.632f*seam)*(1.f-.136f*wet-.16f*flow.x);
        s.ao=1.f-.52f*seam;
        s.rough=.65f-.218f*wet-.157f*flow.x+.084f*seam;
        s.coat=(.22f+.31f*saturate(n.y))*wet+.35f*flow.x;
    }else if(k==13u){
        weirMaterial(s,i,f);
    }else if(k==2u || k==7u){
        float2 grain=k==7u?uv.yx:uv;
        float plank=grain.y*8.627f;
        float trim=stoneLine(float2(.5f-abs(fract(plank)-.5f)),float2(fwidth(plank)),.012f).x;
        // Offset successive boards without differencing two unrelated
        // texels at the joint. The gradients follow the continuous grain.
        float board=hash21(float2(floor(plank),.812));
        float2 metric=grain*float2(.662,1.32);
        float2 source=metric+float2(board,0);
        float2 st=quadrant(source,float2(0,.5));
        float2 mirror=1.f-2.f*step(.5f,fract(.5f*source));
        float2 dx=dfdx(metric)*.488f,dy=dfdy(metric)*.488f;
        gradient2d grad(dx*mirror,dy*mirror);
        float2 stepUV=max(1.f/float2(finishes.get_width(),finishes.get_height()),max(abs(dx),abs(dy)));
        stepUV=min(stepUV,float2(.497,.997)-st);
        float3 oak=finishes.sample(clampFilter,st,grad).rgb;
        float u=finishes.sample(clampFilter,st+float2(stepUV.x,0),grad).r;
        float v=finishes.sample(clampFilter,st+float2(0,stepUV.y),grad).r;
        bool underside=k==2u && n.y<-.58f;
        float relief=(underside?.126f:.242f)*pavingDetail(fwidth(grain));
        s.normal=tangentNormal(n,i.w,grain,(oak.r-float2(u,v))*mirror*relief);
        s.albedo=linearize(oak)*float3(.774,.617,.505)*(1.f-.53f*trim)*(.954f+.092f*board);
        s.rough=(underside?.648f:.486f)+.155f*trim+(oak.g-.61f)*.075f;
        s.coat=underside?0.f:.058f;
    }else if(k==1u || k==6u || k==9u){
        float wet=rainOnStone(i.w,f)*(.62f+.38f*n.y);
        float2 flow=stoneRunoff(uv,wet*(1.f-abs(n.y)),f);
        // Fine brushed metal reads as a satin band beyond a few metres.
        float2 grain=uv*(abs(n.y)>.58f?float2(2,165):float2(165,2));
        float2 span=fwidth(grain);
        float resolved=1.f-smoothstep(.19f,.92f,max(span.x,span.y));
        float brushing=(noise2(grain)-.5f)*resolved;
        s.albedo=(k==1u?float3(.023,.026,.028):float3(.314,.179,.066))*(1.f+.112f*brushing);
        s.rough=(k==1u?.393f:.357f)-.096f*wet-.077f*flow.x+.056f*brushing+.026f*(1.f-resolved);
        s.metal=k==1u?.62f:.84f;
        s.coat=.34f*wet+.33f*flow.x;
        s.normal=tangentNormal(n,i.w,uv,float2(flow.y*.064f,0));
    }else if(k==3u){
        bool opal=i.fx.x>1.5f;
        float strength=opal?3.95f:3.21f;
        if(opal){
            float flute=i.uv.x*24.f;
            strength*=1.f+.091f*cos(tau*flute)*(1.f-smoothstep(.07f,.51f,fwidth(flute)));
            strength*=.69f+.31f*smoothstep(0.f,.24f,min(i.uv.y,1.f-i.uv.y));
        }
        s.albedo=opal?float3(.296,.157,.052):float3(.35,.25,.107);
        s.emission=(opal?float3(1,.372,.078):warmLED)*strength*f.climate.w;
        s.rough=opal?.267f:.329f;
    }else{
        bool split=k==12u;
        bool cap=k==8u || k==10u || k==11u;
        bool cut=split || cap;
        float2 tile=uv*(k==5u?float2(.62,.44):float2(1.22,2.61));
        float2 pixel=fwidth(tile);
        tile.x+=.5f*fmod(abs(floor(tile.y)),2.f);
        float2 face=fract(tile)-.5f;
        float2 edges=stoneLine(.5f-abs(face),pixel,.0054f);
        float seam=cut?0.f:max(edges.x,edges.y);
        float2 st=quadrant(uv*(split?float2(.75,1.14):float2(.67,.79)),float2(.5,.5));
        float3 granite=linearize(finishes.sample(clampFilter,st).rgb);
        float3 color=mix(granite,dot(granite,float3(.2126,.7152,.0722)),.36f);
        float scale=split?.677f:cap?.77f:k==5u?.574f:.761f+.18f*hash21(floor(tile));
        float wet=rainOnStone(i.w,f)*smoothstep(-1.f,-.38f,n.y);
        float2 flow=stoneRunoff(uv,wet*(1.f-saturate(n.y)),f);
        float resolved=pavingDetail(fwidth(uv));
        float2 slope=seam*face*(.238f*resolved);
        if(k==10u){
            // The projecting nose is a separate mesh with no stair ID.
            bool court=i.w.z<0.f;
            float stepIndex=round(i.w.y/(court?.16f:.17619048f));
            float supply=wet*saturate(.18f*wet+.82f*f.climate.x);
            float3 stream=stepRunoff(i.w,n.y>.72f,court,stepIndex,supply,f);
            slope+=stream.yz;
            flow.x=stream.x;
        }else slope.x+=flow.y*.093f;
        if(split){
            float2 raw=uv*float2(25,57);
            float detail=1.f-smoothstep(.25f,1.44f,max(fwidth(raw).x,fwidth(raw).y));
            float2 cleft=float2(noise2(raw),noise2(raw+17.f))-.5f;
            slope+=cleft*(.276f*detail)*(1.f-.31f*wet);
            scale+=.177f*cleft.x*detail;
        }
        float relief=(split?1.06f:cap?.28f:.73f)*mix(.21f,1.f,resolved)*(1.f-.41f*wet);
        s.normal=bumpStone(finishes,st,float2(1),n,i.w,relief);
        s.normal=tangentNormal(s.normal,i.w,uv,slope);
        s.albedo=color*scale*float3(.917,.988,1.133)*(1.f-.54f*seam)*(1.f-.127f*wet-.177f*flow.x);
        s.rough=max(.136f,(split?.669f:cap?.54f:.608f)-(cap?.283f:split?.218f:.168f)*wet-
                    .169f*flow.x+.143f*seam+.084f*(granite.g-.28f));
        s.coat=saturate(wet*(cap?.58f:split?.194f:.18f)+.48f*flow.x);
        s.ao=1.f-.29f*seam;
    }
}
