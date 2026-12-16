// The eye, glazing and moving water evaluate the same world-space sky.
struct Horizon {
    texture2d<float> panorama, coast, ocean;
    texture3d<float> humidity;
    texture2d<float> boards, slate, foliage, gallery;
};
inline float2 shoreUV(float3 d) {
    // Register the return bay against the south-facing glass. Match the
    // coast plate's perspective and horizon on either side of the cape.
    if(d.z>max(0.f,-.69f*d.x))return float2(.575,.696)+float2(.53828,.95643)*d.xy/max(.001f,d.z);
    float facing=max(.001f,dot(d.xz,float2(-.37,-.92903175)));
    return float2(.5,.696)+float2(.53828,.95643)*float2(dot(d.xz,float2(.92903175,-.37)),d.y)/facing;
}
inline float2 openWaterUV(float3 d){
    float y=.596f+asin(clamp(d.y,-1.f,1.f))*.914f;
    return float2(.49f+atan2(-d.z,-d.x)*.485f,y);
}
inline float skyMask(float2 coord,float2 band) {
    float2 f=smoothstep(0.f,band,min(coord,1.f-coord));return f.x*f.y;
}
// At steep angles the western photograph ends at the foot of the cliffs.
// Cast onto a horizontal shelf there. Overlap three local patches from
// the rocky foreshore on a triangular lattice. Each covers equal metres
// per texel along both axes and remains inside the valid photograph.
inline float3 cliffShelf(float3 dir,constant Frame &f,texture2d<float> coast,float lod) {
    float2 p=dir.xz*(30.f/max(.32f,-dir.y));
    float2 warp=float2(noise2(p*.135f),noise2(p*.157f+13.1f))-.5f;
    float2 q=p*.156f+.18f*warp;
    float2 grid=float2(q.x-.57735f*q.y,1.1547f*q.y);
    float2 uv=fract(grid);
    float flip=step(1.f,uv.x+uv.y);
    float2 cell=floor(grid)+flip;
    float side=1.f-2.f*flip;
    float2 d=(uv-flip)*side;
    float3 weight=float3(1.f-d.x-d.y,d);
    weight=weight*weight*(3.f-2.f*weight);
    float surge=.6f*sin(p.x*.67f-1.73f*f.eye.w+2.8f*warp.y)+.4f*sin(p.y*.85f+f.eye.w);
    float3 colour=0.f;
    for(int j=0;j<3;j++){
        float2 node=cell+side*float2(j==1,j==2);
        float2 centre=float2(node.x+.5f*node.y,.8660254f*node.y);
        float2 variation=hash22(node+17.1f)-.5f;
        float gap=-centre.x*6.41f+variation.x*7.f;
        float coastward=smoothstep(19.f,35.f,gap);
        float2 source=gap<16.f?float2(.703,.31)+variation*float2(.33,.27):
            float2(.213f-.088f*coastward,.153f)+variation*float2(.084,.089);
        float angle=tau*hash21(node+33.71f);
        float2 axis=float2(cos(angle),sin(angle));
        float2 offset=q-centre;
        float2 patch=float2(dot(offset,axis),dot(offset,float2(-axis.y,axis.x)));
        float2 sampleUV=source+patch*float2(.058f,.103f);
        sampleUV.x+=.0028f*surge*coastward;
        colour+=weight[j]*coast.sample(clampFilter,sampleUV,level(lod)).rgb;
    }
    colour/=max(.01f,weight.x+weight.y+weight.z);
    float foam=smoothstep(.25f,.53f,colour.b)*smoothstep(.052f,.167f,colour.b-colour.r);
    float grit=noise2(p*2.68f+warp)-.5f;
    return colour*float3(.865,.895,.895)*(.982f+.16f*grit+.088f*foam*surge);
}
// Both the sea and the clouds see this slow modulation of the source. Wind
// travel is integrated in Player, so changing the wind never jumps a cloud.
inline float skyBreakPower(constant Frame &f) {
    float thin=noise2(float2(7.13f,11.72f)-f.door.zw*.0092f);
    float exposure=1.f+.39f*(.87f-saturate(f.environment.x));
    return (.88f+.247f*thin-.069f*(f.weather.z-.6f))*exposure;
}

// Angular source shared by cloud transmission and the ocean's reflection.
inline float stormCore(float3 d,constant Frame &f) {
    // 100: during a flash the cloud core sits at the event's source position
    // (breakDirection*optics.y, the same strike Sound uses); without a flash
    // (optics.y==0) keep the old world-locked cell exactly.
    float3 cell=normalize(breakDirection+float3(.296f,.144f,-.311f));
    if(f.optics.y>0.f){
        float range=max(470.f,f.optics.y);
        float3 src=breakDirection*range+float3(.296f,.144f,-.311f)*(range/880.f);
        cell=normalize(src-f.eye.xyz);
    }
    return powr(saturate(dot(d,cell)),13.f)*(.71f+.39f*f.skyTint.w);
}

inline float humidityAt(texture3d<float> tex,float3 p) {
    constexpr sampler volumeFilter(address::repeat,filter::linear);
    return tex.sample(volumeFilter,p,level(0)).r;
}

// Curved slabs in kilometres. Near the horizon this keeps the length of
// each grazing ray finite. The eye and the medium move independently.
inline float3 cloudPierce(float3 d,float height,float3 eye) {
    float h=height-.001f*eye.y;
    float path=2.f*h/(d.y+sqrt(d.y*d.y+.0026f*h));
    return float3(d.xz*path+eye.xz*.001f,height).xzy;
}
// RGB is linear daylight radiance. Alpha carries the optical response to
// lightning, which remains visible when daylight is turned down at night.
inline float4 clouds(float3 d,float jitter,constant Frame &f,texture3d<float> tex,bool full) {
    float amount=saturate(f.environment.x);
    float mist=clamp(f.environment.z,0.f,2.f);
    float storm=smoothstep(.025f,.84f,amount);
    // The clock changes the vertical distribution. Day/night intensity
    // and the colour of the incident light are supplied by the player.
    float sunHeight=-cos(f.environment.w*(tau/24.f));
    float gradient=saturate(d.y*(1.16f-.24f*sunHeight));
    float3 clearSky=mix(float3(.232f,.352f,.461f),float3(.055f,.134f,.26f),gradient);
    float low=1.f-smoothstep(.004f,.046f+.022f*mist,d.y);
    float3 haze=float3(.098f,.17f,.249f);
    if(amount<=.001f)return float4(mix(clearSky,haze,low*saturate(.31f+.63f*mist)),0.f);
    float2 drift=f.door.zw*.001f;
    // Every deck rides the same integrated wind travel at its own rate, so a
    // wind turn stays continuous while the layers shear and fold independently
    // of each other. All offsets are world-anchored; the camera never moves
    // the cloud field.
    float2 sway=float2(sin(f.door.zw.x*.083f+f.door.zw.y*.041f),
                       cos(f.door.zw.y*.071f-f.door.zw.x*.047f));
    // Below the ceiling the view runs through an offshore bank. Stop the
    // ray at its back rather than stretching a horizontal slice to infinity.
    float overhead=smoothstep(.164f,.519f,d.y);
    float3 eye=f.eye.xyz*.001f;
    float3 bottom=mix(eye+d*.972f,cloudPierce(d,.182f,f.eye.xyz),overhead);
    float3 top=mix(eye+d*1.792f,cloudPierce(d,.285f,f.eye.xyz),overhead);
    float3 deck=mix(eye+d*3.681f,cloudPierce(d,.893f,f.eye.xyz),overhead);
    float bankDepth=length(top-bottom);
    deck.xz-=drift*5.6f+.030f*sway;
    bottom.xz-=drift*2.35f+.018f*sway.yx;
    top.xz-=drift*3.9f-.024f*sway;
    float high=humidityAt(tex,deck*float3(.314f,.52f,.314f));
    float scales=humidityAt(tex,deck*.974f+float3(.11f,.625f,.718f));
    float3 lower=bottom*float3(.694f,1.43f,.694f);
    float3 upper=top*float3(.694f,1.43f,.694f);
    float scud=humidityAt(tex,lower*2.37f+float3(.917f,.24f,.122f));
    float shoulder=humidityAt(tex,lower*.924f+float3(.423f,.615f,.28f));
    float tatters=full?humidityAt(tex,lower*6.54f+scud*.163f+float3(.671f,.41f,.118f)):scales;
    float tufts=humidityAt(tex,lower*float3(5.78f,4.21f,5.78f)+float3(.446f,.702f,.818f));
    float wisps=full?humidityAt(tex,lower*float3(13.3f,6.9f,13.3f)+tatters*.067f):tufts;
    float veil=.14f*scud+.31f*tatters+.34f*tufts+.21f*wisps;
    float torn=smoothstep(.401f,.648f,veil);
    float ragged=.42f*scud+.26f*scales+.21f*high+.11f*tatters-.5f;
    float bank=smoothstep(.05f,.185f,d.y+.056f*ragged);

    // An extended patch of illumination seen through two sheared banks,
    // with a bright silver lip wherever the optical depth falls away.
    float side=dot(d.xz,float2(-breakDirection.z,breakDirection.x));
    float slope=d.y-breakDirection.y+.006f+.04f*ragged+.011f*(shoulder-.5f)+.018f*(tufts-.5f);
    float toward=smoothstep(.73f,.975f,dot(d,breakDirection));
    // The opening is narrow: a broad glow washes the whole western sky to
    // grey, so keep the soft lip close to the slit and let the sharp core
    // carry the light.
    float illumination=exp2(-side*side*38.f)*toward;
    float overcast=illumination*exp2(-slope*slope*740.f);
    // Ragged lower and upper lips intercept different parts of the source.
    // The narrow opening follows their overlap as the banks shear apart.
    float slit=smoothstep(-.026f,.002f,slope+.012f*(scales-.5f))
              *(1.f-smoothstep(.000f,.024f,slope+.013f*(tatters-.5f)));
    float offset=side+.0021f+.0025f*(scales-.5f);
    float aperture=exp2(-offset*offset*1950.f)*slit*toward*storm;
    float source=skyBreakPower(f);
    float incoming=source*(.008f*overcast+.98f*aperture);
    float bright=saturate(.24f+.49f*high+.29f*scales+.48f*(amount-.87f));
    // Final-target sky: a brighter, bluer storm deck. The upper mass reads
    // blue-grey while the low base over the gap stays deeper, so the narrow
    // hot gap and its silver beams keep their local contrast.
    float3 skylight=mix(float3(.230f,.425f,.630f),float3(.135f,.295f,.515f),bright);
    // Cloud bases sit in their own shadow unless the gap lights them.
    skylight*=1.f-.33f*bank-.06f*bank*(1.f-.75f*illumination);
    skylight+=float3(.705f,.871f,1.f)*incoming*(1.27f-.78f*scales);
    skylight*=1.f-.78f*(1.f-smoothstep(.02f,.09f,d.y));
    skylight*=mix(float3(1.f,.94f,.87f),float3(1.f,1.07f,1.17f),smoothstep(.04f,.22f,d.y));
    skylight=mix(clearSky,skylight,storm);
    // b24/b29: trim blue/ambient lift; gap stays hot via incoming.
    skylight*=float3(1.04f,.97f,.92f);

    // Front-to-back extinction. Interpolate the two slab intersections
    // instead of solving the curved-ray quadratic for every density tap.
    uint steps=full?(f.lens.y>2.5f?22u:(f.lens.y>1.5f?15u:(f.lens.y>.5f?9u:6u))):4u;
    float delta=1.f/float(steps);
    float tauStep=delta*bankDepth*14.6f*min(1.f,amount*2.f);
    float3 edgeOffset=float3(drift.x,-f.lens.w*.00037f,drift.y);
    float cover=.041f*f.weather.z+.027f*f.climate.x-.122f*aperture
                +.108f*(scud-.5f)+.42f*(amount-.87f);
    float3 scatter=0.f;
    float through=1.f;
    for(uint i=0;i<steps && through>.048f;i++){
        float k=(float(i)+.31f+.38f*jitter)*delta;
        float3 p=mix(lower,upper,k);
        float base=humidityAt(tex,p);
        float cell=base-.393f+cover-1.24f*(k-.43f)*(k-.43f);
        if(cell<-.126f)continue;
        float erosion=humidityAt(tex,p*3.18f+float3(.12f,.539f,.93f)+edgeOffset);
        float rho=cell+.257f*(erosion-.53f);
        if(rho<=0.f)continue;
        float occlusion=humidityAt(tex,p+breakDirection*.086f);
        float silver=exp2(-max(.0f,occlusion-.258f)*6.8f);
        float coverage=1.f-exp2(-rho*tauStep);
        float3 interior=mix(float3(.032f,.060f,.096f),float3(.128f,.200f,.268f),silver);
        interior*=1.29f-.41f*base+.18f*(erosion-.5f);
        // Density and light direction darken the underside of thick bases
        // while the gap-facing tops keep their silver.
        float shade=1.f-.12f*smoothstep(.32f,.72f,base)*(1.f-.72f*illumination)
                       *(1.f-.35f*k);
        interior*=shade;
        interior+=float3(.85f,.944f,1.f)*(incoming*(.097f+.873f*silver));
        scatter+=interior*(coverage*through);
        through*=1.f-coverage;
    }
    float3 cloud=skylight*through+scatter;
    // The ragged lip of a high deck admits a thin shaft. Multiply scattered
    // light escapes through a much wider part of the same cloud. A second,
    // lower shelf interrupts that diffuse light as it crosses the wind.
    if(d.y>.306f){
        float2 axis=normalize(breakDirection.xz+float2(.389f,-.286f));
        float facing=smoothstep(.54f,.8f,dot(d.xz,axis));
        float crossFlow=dot(d.xz,float2(-axis.y,axis.x))+.32f*(d.y-.43f);
        crossFlow+=.079f*ragged+.022f*(tufts-.5f)+.028f*(scud-.5f);
        float deckHeight=d.y+.071f*(shoulder-.5f)+.049f*(scud-.5f);
        float curl=.087f*(scud-.5f)+.067f*(tufts-.5f)+.049f*(high-.5f);
        float lip=d.y+clamp(.42f*curl,-.012f,.014f)*smoothstep(.37f,.407f,d.y);
        float edge=1.f-smoothstep(.014f,.101f,abs(crossFlow+.009f+.27f*curl));
        float exposed=smoothstep(.373f,.392f,lip)*(1.f-smoothstep(.407f,.481f,deckHeight));
        float leak=clamp(.76f+1.52f*(.51f-veil)+.69f*(through-.29f),.18f,1.24f);
        float silver=edge*exposed*leak;
        float spill=smoothstep(.369f,.402f,lip)*(1.f-smoothstep(.494f,.551f,deckHeight));
        float wide=(1.f-smoothstep(.26f,.53f,abs(crossFlow)))*(.153f+.314f*smoothstep(.448f,.51f,deckHeight));
        float halo=exp2(-234.f*(crossFlow-.063f)*(crossFlow-.063f));
        float wing=1.f-smoothstep(.078f,.326f,abs(side+.64f*curl));
        float penumbra=(1.f-smoothstep(.434f,.518f,deckHeight+.36f*curl))*(2.02f*halo+2.63f*wing);
        float depth=clamp(1.f+1.21f*(.5f-scud)+.87f*(.5f-high),.51f,1.49f);
        float sheet=spill*(wide+penumbra*depth)*(.27f+.891f*leak);
        float ambient=smoothstep(.306f,.612f,d.y)*(.47f+.53f*saturate(-d.x));
        float3 vault=cloud*1.97f+dot(cloud,float3(.213,.715,.072))*float3(2.19,2.52,2.83);
        float3 scatterLight=float3(.58f,.808f,1.f)*sheet+float3(.828f,.915f,.991f)*(5.51f*silver);
        cloud+=source*storm*(ambient*vault+scatterLight*facing);
    }
    cloud*=mix(1.f,clamp(.973f+.446f*ragged+.24f*(scud-.5f)+.41f*(veil-.5f),.78f,1.30f),storm);
    // Thin translucent sheets drift across the opening at different depths
    // and dim it, so the tear keeps layered edges instead of reading as a
    // flat white cut-out.
    float wisp=smoothstep(.38f,.56f,veil)*(1.f-smoothstep(.58f,.74f,veil));
    float tear=smoothstep(.06f,.42f,overcast+.7f*aperture);
    cloud=mix(cloud,cloud*.82f,wisp*tear*.32f);
    if(d.y<.368f){
        float fringe=smoothstep(.236f,.715f,.47f*high+.33f*tatters+.2f*scales);
        cloud+=float3(.955f,.964f,.989f)*aperture*source*(.093f+.209f*torn);
        float litEdge=exp2(-184.f*(veil-.622f)*(veil-.622f));
        float relief=overcast*(.126f+.208f*fringe+.41f*torn+.297f*litEdge)*storm;
        cloud+=float3(.133f,.195f,.257f)*relief*(1.f-.64f*aperture);
        // Looking under the bank, the longest path runs below its rolling
        // base. Grazing light also catches small exposed edges above the gap.
        float ledge=d.y+.062f*ragged+.047f*(shoulder-.5f)+.019f*(scud-.5f);
        float shelf=smoothstep(.082f,.138f,ledge)*(1.f-smoothstep(.198f,.283f,ledge));
        float shadow=shelf*(.846f-.554f*illumination*illumination)*storm;
        float3 diffuse=float3(.015f,.037f,.067f)*(.84f+.34f*scud+.32f*ragged);
        cloud=mix(cloud,diffuse,shadow);
        float scatterAbove=smoothstep(.125f,.202f,ledge)*(1.f-smoothstep(.216f,.295f,ledge));
        cloud+=float3(.015f,.023f,.035f)*scatterAbove*illumination*illumination*storm;
        float shear=slope-.191f*side+.036f*(high-.5f)+.021f*(scud-.5f);
        float rift=exp2(-shear*shear*1950.f)*illumination*smoothstep(.071f,.181f,side);
        cloud+=float3(.138f,.202f,.26f)*rift*source*storm*(.41f+1.36f*torn);
        cloud=mix(cloud,dot(cloud,float3(.2126f,.7152f,.0722f))*float3(.92f,.989f,1.041f),aperture*.42f);
    }
    // The low deck is less strongly illuminated at grazing solar angles.
    cloud*=1.f+.16f*sunHeight*storm*(gradient-.21f);
    haze+=float3(.065f,.085f,.099f)*(overcast*storm);
    float extinction=low*saturate(.31f+mist*(.63f+.047f*ragged*storm));
    float response=0.f;
    if(f.air.x>.0001f){
        float dense=(1.f-through)*(.52f+.48f*high);
        float flank=saturate(.45f*veil+.55f*scales);
        response=storm*(.25f+.87f*dense+.47f*flank)*(.28f+1.34f*stormCore(d,f))*(1.f-.56f*extinction);
    }
    return float4(mix(cloud,haze,extinction),response);
}

// The coastline is an existing distant landscape survey. Its angular
// silhouette occludes the moving sky. Account for the shorter eye-to-land
// distance on the near side of the bay as the observer walks inland.
inline float capeRange(float2 coast) {
    float stepBack=smoothstep(.215f,.687f,coast.x);
    return 1.f/mix(.00036f,.0037f,stepBack);
}
inline float capeLine(float x){
    return .699f+.034f*smoothstep(.209f,.32f,x)+.016f*smoothstep(.318f,.432f,x)
        +.041f*smoothstep(.452f,.57f,x)+.258f*smoothstep(.646f,1.139f,x);
}

inline float3 capeMist(float3 colour,float3 d,float2 coast,float range,
                        constant Frame &f,texture3d<float> tex,bool full) {
    float mist=clamp(f.environment.z,0.f,2.f);
    float distance=saturate(range*.00055f);
    float3 q=f.eye.xyz+d*min(range*.63f,1210.f);
    float gust=weatherGust(f.eye.w,q*.063f,f.weather.xy);
    // A slow bank clings to the slopes. Faster, vertically stretched rain
    // curtains cross it at a different depth in the valley.
    float altitude=1.f-smoothstep(14.f,128.f,q.y+26.f);
    q.xz-=f.door.zw*1.36f;
    float3 p=q*float3(.0024f,.0041f,.0024f);
    float patch=humidityAt(tex,p);
    float3 current=p*float3(3.45f,1.15f,3.9f)+.3f;
    current.xz-=f.door.zw*.0067f;
    float strip=full?humidityAt(tex,current):patch;
    // A finer humidity sample breaks the fog into banks: some spurs stand
    // clear while the next ridge sinks into the layer.
    float local=humidityAt(tex,p*float3(1.83f,3.11f,1.83f)+float3(.37f,.61f,.19f));
    float bank=smoothstep(.34f,.72f,.52f*patch+.28f*strip+.36f*local);
    float shaft=saturate(.58f*patch+.42f*strip-.08f+.11f*gust);
    float height=coast.y-capeLine(coast.x)+.064f+.029f*(patch-.5f);
    float valley=exp2(-height*height*284.f)*altitude;
    float rainy=saturate(.164f+.49f*f.climate.x+.232f*f.weather.z);
    // Fog hugs the bay (low altitude) and the ridge folds; the open slopes
    // and far crests stay clearer so successive ridges read separately.
    float low=altitude*altitude;
    float depth=mist*(.024f+.50f*distance*distance+.52f*valley+.34f*bank*(.35f+.65f*low))*(.17f+.96f*shaft);
    float density=1.f-exp2(-depth-.30f*rainy*strip*distance);
    float3 haze=mix(float3(.040f,.076f,.118f),float3(.105f,.17f,.232f),shaft);
    // The inherited shore has bright spray in its recessed folds. Keep
    // the breaking surf outside the lee shadow of the headland.
    float hills=smoothstep(.36f,.437f,coast.x)*smoothstep(.556f,.651f,coast.y);
    float spray=smoothstep(.077f,.236f,dot(colour,float3(.213f,.715f,.072f)));
    float shadow=hills*valley*spray*(.19f+.215f*f.environment.x);
    return mix(colour*(.89f-shadow),haze,density);
}

// The offshore continuation is defined next to the swell in Ocean.metal.
inline float3 farSea(float3 background,float3 dir,float2 coast,float2 west,
                     constant Frame &f,bool full);

inline float3 horizonLight(float3 dir,constant Frame &f,thread const Horizon &env,float jitter,bool full){
    float2 wide=shoreUV(dir),plate=openWaterUV(dir);
    float front=max(smoothstep(.0f,.35f,dot(dir.xz,float2(-.37f,-.92903175f))),smoothstep(.62f,.84f,dir.z));
    float range=capeRange(wide);
    float land=front*skyMask(wide,float2(.104f,.069f))*smoothstep(.564f,.692f,wide.y);
    float3 relative=f.eye.xyz-float3(5.59f,5.4f,14.03f);
    float2 coast=mix(wide,shoreUV(dir*range+relative),land);
    float crest=capeLine(coast.x);
    float ridges=smoothstep(crest-.016f,crest+.013f,coast.y)*smoothstep(-.001f,.008f,dir.y);
    float seaSide=smoothstep(.12f,.64f,-dir.x);
    float mist=clamp(f.environment.z,0.f,2.f);
    float sky=mix(smoothstep(.075f,.234f,dir.y),smoothstep(.001f,.024f,dir.y),seaSide);
    sky=mix(sky,ridges,land);
    float3 colour=0.f;
    float lightning=.15f;
    if(sky<.999f){
        float elev=asin(clamp(dir.y,-1.f,1.f));
        float2 uv=float2(.528f+atan2(dir.x,-dir.z)/tau,.5f+elev/pi);
        float lod=full?0.f:1.25f;
        float seaWeight=skyMask(plate,float2(.095,.079)),bayWeight=skyMask(coast,float2(.122,.105));
        float3 c=0.f;
        if(max(seaWeight,bayWeight)<.999f){
            float3 rear=env.panorama.sample(clampFilter,float2(.56f+dir.x*.142f,.5f+elev/pi),level(lod)).rgb;
            float2 east=float2(.534f-.113f*dir.z,.488f+elev*.349f);
            float3 inland=env.panorama.sample(clampFilter,east,level(lod)).rgb*float3(.90,.92,.95);
            float3 layer=mix(env.panorama.sample(repeatFilter,uv,level(lod)).rgb,inland,smoothstep(.61f,.749f,uv.x));
            c=mix(layer,rear,smoothstep(.16f,.82f,dir.z))*float3(.88,.925,.99);
            if(dir.y<-.32f)c=mix(c,cliffShelf(dir,f,env.coast,lod),smoothstep(.32f,.515f,-dir.y));
        }
        if(seaWeight>.001f)c=mix(c,env.ocean.sample(clampFilter,plate,level(lod)).rgb,seaWeight);
        if(bayWeight>.001f){
            float3 beach=env.coast.sample(clampFilter,coast,level(lod)).rgb*float3(.93,.924,.933);
            c=mix(c,beach,bayWeight);
        }
        float air=land*smoothstep(.186f,.341f,coast.x);
        float maritime=(1.f-air)*exp2(-abs(dir.y)*79.f)*seaSide;
        c=mix(c,float3(.348f,.442f,.515f),maritime*(1.f-exp2(-2.55f*mist)));
        colour=linearize(farSea(c,dir,wide,plate,f,full));
        if(air>.001f)colour=mix(colour,capeMist(colour,dir,coast,range,f,env.humidity,full),air);
        lightning+=.22f*mist*(maritime+air*saturate(range*.00068f));
    }
    if(sky>.001f){
        float4 layer=clouds(dir,jitter,f,env.humidity,full);
        float height=coast.y-crest;
        float haze=land*smoothstep(.231f,.43f,coast.x)*exp2(-height*height*732.f);
        float3 skyLight=mix(layer.rgb,float3(.072f,.142f,.206f),haze*(1.f-exp2(-mist))*.7f);
        colour=mix(colour,skyLight,sky);
        lightning=mix(lightning,.15f+layer.w,sky);
    }
    return colour*f.skyTint.rgb*(f.climate.z*1.16f)+f.air.x*lightning*float3(.56f,.675f,.8f);
}
