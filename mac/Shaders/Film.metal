// History is stored in linear light at unjittered sensor centres, with
// eye-space depth in the spare channel. The projection jitter belongs
// only to the measurement. Never resample a stationary image recursively.
inline float luminance(float3 x){return dot(x,float3(.2126,.7152,.0722));}
// Reconstruct geometric coverage on the fixed live pixel grid. Compare both
// sides of the edge along its tangent: the nearer end that crosses the
// current pixel sets the covered fraction. Straight silhouettes retain
// full contrast. The frozen camera measures coverage with real subsamples.
inline float aaValue(float3 c){
    return sqrt(max(0.f,luminance(c)));
}
// The live edge detector and the temporal clip box need the same 3x3
// samples. Retain four reductions instead of reloading nine texels.
struct FilmMoments {
    float3 low,high,sum,squares;
};
inline void filmInclude(thread FilmMoments &box,float3 value){
    box.low=min(box.low,value);
    box.high=max(box.high,value);
    box.sum+=value;
    box.squares+=value*value;
}
inline float2 edgeEnd(texture2d<float> image,float2 centre,float2 tangent,
                      float2 across,float mid,float contrast,float support,float2 first){
    constexpr float steps[10]={1.f,2.f,3.f,4.f,6.f,9.f,13.f,18.f,24.f,32.f};
    float last=0.f;
    for(uint i=0;i<10;i++){
        float a=first.x,b=first.y;
        if(i>0){
            float2 p=centre+tangent*steps[i];
            a=aaValue(image.sample(clampFilter,p,level(0)).rgb);
            b=aaValue(image.sample(clampFilter,p+across,level(0)).rgb);
        }
        float delta=(a+b)*.5f-mid;
        // A dim stone lip can change brightness along its length. Allow
        // common-mode shading drift only on locally aligned edge pairs.
        if(abs(delta)>(.255f+.13f*support)*abs(contrast) || (b-a)*contrast<0.f){
            // End of a run. Texture crossing both sides is not a clean end.
            float coverage=saturate(1.28f+.25f*support-abs(b-a)/abs(contrast));
            return float2((last+steps[i])*.5f,delta*contrast>0.f ? coverage : 0.f);
        }
        last=steps[i];
    }
    return float2(38.f,0.f);
}
// Glazing stores positive pane distance, otherwise nonpositive rain residue.
// Follow the actual interface past varying transmitted colour. A near-vertical
// rail can run for >100 rows before it advances one column. Integer fetches
// keep a neighbouring pane from leaking into the binary test.
inline float2 paneEnd(texture2d<float> image,int2 centre,int2 tangent,
                      int2 across,int2 limit,bool pane){
    constexpr int steps[14]={1,2,3,4,6,9,13,18,24,32,45,64,88,116};
    int last=0;
    for(uint i=0;i<14;i++){
        int2 p=clamp(centre+tangent*steps[i],int2(0),limit);
        bool a=image.read(uint2(p)).w>0.f;
        bool b=image.read(uint2(p+across)).w>0.f;
        if(a!=pane || b==pane){
            // A crossing of both samples is an intersection, not a ramp.
            return float2(.5f*float(last+steps[i]),a==b && a!=pane ? 1.f:0.f);
        }
        last=steps[i];
    }
    return float2(130.f,0.f);
}
inline float3 edgeCoverage(texture2d<float> image,depth2d<float,access::read> depth,
                    uint2 id,float2 uv,float2 pitch,float3 centre,uint group,bool pane,
                    float z0,bool historyValid,thread FilmMoments &box){
    int2 q=int2(id);
    float4 n=image.read(uint2(q+int2(0,-1))),s=image.read(uint2(q+int2(0,1)));
    float4 w=image.read(uint2(q+int2(-1,0))),e=image.read(uint2(q+int2(1,0)));
    float C=aaValue(centre),N=aaValue(n.rgb),S=aaValue(s.rgb),W=aaValue(w.rgb),E=aaValue(e.rgb);
    float peak=max(C,max(max(N,S),max(W,E)));
    float span=peak-min(C,min(min(N,S),min(W,E)));
    bool flatPatch=span<max(.024f,.109f*peak);
    if(flatPatch && !historyValid)return centre;
    float3 nw=image.read(uint2(q+int2(-1,-1))).rgb;
    float3 ne=image.read(uint2(q+int2(1,-1))).rgb;
    float3 sw=image.read(uint2(q+int2(-1,1))).rgb;
    float3 se=image.read(uint2(q+int2(1,1))).rgb;
    if(historyValid){
        filmInclude(box,nw); filmInclude(box,n.rgb); filmInclude(box,ne);
        filmInclude(box,w.rgb); filmInclude(box,centre); filmInclude(box,e.rgb);
        filmInclude(box,sw); filmInclude(box,s.rgb); filmInclude(box,se);
    }
    if(flatPatch)return centre;
    float NW=aaValue(nw),NE=aaValue(ne),SW=aaValue(sw),SE=aaValue(se);
    float hor=2.f*abs(N+S-2.f*C)+abs(NW+SW-2.f*W)+abs(NE+SE-2.f*E);
    float ver=2.f*abs(E+W-2.f*C)+abs(NW+NE-2.f*N)+abs(SW+SE-2.f*S);
    bool paneY=(n.w>0.f)!=(s.w>0.f),paneX=(w.w>0.f)!=(e.w>0.f);
    bool h=paneY!=paneX ? paneY : hor>=ver;
    bool seam=h?paneY:paneX;
    float a=h?N:W,b=h?S:E;
    bool pos=seam ? (((h?s.w:e.w)>0.f)!=pane) : abs(b-C)>abs(a-C);
    float next=pos?b:a;
    float3 adjacent=pos?(h?s.rgb:e.rgb):(h?n.rgb:w.rgb);
    float contrast=next-C;
    if(abs(contrast)<(seam?.012f:.275f*span))return centre;
    int2 step=h?int2(0,1):int2(1,0);
    int2 delta=pos?step:-step;
    float z1=depth.read(uint2(q+delta));
    float silhouette=smoothstep(.004f,.043f,abs(z1-z0)/max(.000014f,max(z1,z0)));
    bool plant=!pane && (group==4u || group==5u);
    bool liquid=!pane && (group==8u || group==9u);
    float support=0.f;
    float2 left,right;
    if(seam){
        int2 along=h?int2(1,0):int2(0,1);
        int2 limit=int2(image.get_width(),image.get_height())-1;
        left=paneEnd(image,q,-along,delta,limit,pane);
        right=paneEnd(image,q,along,delta,limit,pane);
    }else{
        float2 firstL=float2(h?W:N,pos?(h?SW:NE):NW);
        float2 firstR=float2(h?E:S,pos?SE:(h?NE:SW));
        if(group<=3u && !pane && z0>0.f && peak<.36f){
            float parallel=max((firstL.y-firstL.x)/contrast,(firstR.y-firstR.x)/contrast);
            float direction=max(hor,ver)/(min(hor,ver)+.0001f);
            support=smoothstep(.38f,.82f,parallel)*smoothstep(1.05f,1.85f,direction)
                    *(1.f-smoothstep(.24f,.36f,peak));
        }
        float2 across=float2(delta)*pitch,along=h?float2(pitch.x,0):float2(0,pitch.y);
        float mid=(C+next)*.5f;
        left=edgeEnd(image,uv,-along,across,mid,contrast,support,firstL);
        right=edgeEnd(image,uv,along,across,mid,contrast,support,firstR);
    }
    float total=left.x+right.x;
    float cover=(.5f-min(left.x,right.x)/total)*(left.x<right.x?left.y:right.y);
    // Reduce isolated high contrast impulses on moving fronds and rails,
    // while preserving small capillary rings and continuous material grain.
    float mean=((N+S+W+E)*2.f+NW+NE+SW+SE)*(1.f/12.f);
    float isolation=smoothstep(.23f,.76f,abs(mean-C)/span);
    // An isolated impulse is one pixel whose two across-neighbours agree; a
    // step edge has its two sides on opposite sides of the pixel. Only the
    // former takes the impulse blend, so long rails and window frames keep
    // their contrast instead of being pulled toward the neighbour by a
    // constant floor whenever the edge shifts across a column.
    isolation*=1.f-smoothstep(.78f,.99f,abs(a-b)/max(span,.001f));
    float weight=(liquid?.062f:plant?.314f:.137f)+.091f*silhouette;
    float sub=weight*isolation*isolation;
    float boundary=seam?1.f:max(silhouette,pane?.93f:plant?.83f:liquid?.21f:.87f+.13f*support);
    float amount=max(cover*boundary,sub);
    // Thin emissive trim may terminate on a dark wall. Blend in compressed
    // radiance there so a single pixel cannot light a second full row.
    float3 mixed=mix(centre,adjacent,amount);
    if(peak>1.f){
        float3 root=mix(sqrt(max(centre,0.f)),sqrt(max(adjacent,0.f)),amount);
        mixed=mix(mixed,root*root,.74f);
    }
    return mixed;
}

// A pixel that was hidden by a foreground object one frame ago must not
// inherit that object's history. Camera-induced screen speed is inversely
// proportional to view distance, so a depth step beside the pixel marks a
// foreground velocity boundary. Together with the previous depth, the
// material class under the reprojection and the geometric normal this
// rejects the sky or interior just uncovered behind a palm or a door.
inline float filmDistance(float raw){
    // Reversed-Z depth (near .035, far 1248) -> view distance in metres.
    return raw<=.000002f ? 1e5f : (.035f*1248.f)/(raw*1247.965f+.035f);
}
inline float3 filmNormalAt(depth2d<float,access::read> depth,constant Frame &f,uint2 q,uint2 limit){
    float2 uv=(float2(q)+.5f)*f.viewport.zw;
    float3 p=reconstruct(uv,depth.read(q),f.invViewProj);
    float3 px=reconstruct(uv+float2(f.viewport.z,0),depth.read(uint2(min(q.x+1u,limit.x),q.y)),f.invViewProj);
    float3 py=reconstruct(uv+float2(0,f.viewport.w),depth.read(uint2(q.x,min(q.y+1u,limit.y))),f.invViewProj);
    return safeUnit(cross(px-p,py-p));
}

kernel void temporal(constant Frame &f [[buffer(0)]],
    texture2d<float> source [[texture(0)]],texture2d<float> history [[texture(1)]],
    depth2d<float,access::read> depth [[texture(2)]],texture2d<half,access::read> material [[texture(3)]],
    texture2d<half,access::write> dst [[texture(4)]],uint2 id [[thread_position_in_grid]]){
    if(any(id>=uint2(f.viewport.xy)))return;
    float2 uv=(float2(id)+.5f)*f.viewport.zw;
    float rawDepth=depth.read(id);
    float4 eye=f.invViewProj*float4(uv*float2(2,-2)+float2(-1,1),rawDepth,1);
    float currentZ=1.f/max(eye.w,.001f);
    float3 world=eye.xyz/max(eye.w,1e-7f);
    float4 sample=source.read(id);
    float3 c=sample.rgb;
    bool fixed=f.optics.w>.5f;
    // The exposed alpha is pane distance on glass, but rain transmittance
    // offset elsewhere, so additive ring highlights can turn it positive.
    // Resolve glass from the pane banks instead of the alpha sign.
    GlassPath panes=glassPath(f.eye.xyz,world,f);
    bool glass=(panes.z+panes.x)>0u;
    uint group=uint(round(float(material.read(id).z)*255.f));
    bool useHistory=f.lens.z>.5f && (f.lens.y>.5f || fixed);
    bool interior=!fixed && all(id>0u) && all(id+1u<uint2(f.viewport.xy));
    FilmMoments box={c,c,float3(0),float3(0)};
    if(interior){
        c=edgeCoverage(source,depth,id,uv,f.viewport.zw,c,group,glass,rawDepth,useHistory,box);
    }
    if(useHistory){
        float4 old=f.prevViewProj*(eye*currentZ);
        float2 prev=old.xy*float2(.5f,-.5f)/max(old.w,.001f)+.5f+float2(as_type<half2>(f.stats.w))*f.viewport.zw;
        float speed=length((prev-uv)*f.viewport.xy);
        float count=float(f.stats.z);
        if(old.w>.001f && all(prev>0.f) && all(prev<1.f)){
            bool still=speed<.09f;
            float4 before=history.sample(clampFilter,still?uv:prev,level(0));
            if(fixed && still){
                // A tripod capture with the clock stopped integrates the
                // real coverage of leaf margins, seams and raindrops.
                c=mix(c,before.rgb,min(.994f,count/(count+1.f)));
            }else{
                // History alpha stores depth, negated for glass pixels. A
                // pane or reflection that appeared or vanished invalidates
                // the stored radiance (hasGlass switches, sliding doors).
                bool prevGlass=before.w<0.f;
                float prevZ=abs(before.w);
                float depthErr=abs(old.w-prevZ)/max(.12f,old.w);
                float confidence=1.f-smoothstep(.013f,.053f,depthErr);
                uint2 lim=uint2(f.viewport.xy)-1u;
                int2 pp=clamp(int2(prev*float2(f.viewport.xy)),int2(0),int2(f.viewport.xy)-1);
                // The current material under the reprojection tracks what
                // the history most likely holds for static geometry.
                float familyJump=abs(float(group)/255.f-float(material.read(uint2(pp)).z))>.002f ? 1.f:0.f;
                float normalEdge=0.f;
                if(rawDepth>.0004f && depth.read(uint2(pp))>.0004f){
                    float3 here=filmNormalAt(depth,f,id,lim),there=filmNormalAt(depth,f,uint2(pp),lim);
                    normalEdge=1.f-smoothstep(.34f,.74f,dot(here,there));
                }
                float curDist=filmDistance(rawDepth);
                float nearL=filmDistance(depth.read(uint2(id.x>0u?id.x-1u:0u,id.y)));
                float nearR=filmDistance(depth.read(uint2(min(id.x+1u,lim.x),id.y)));
                float nearD=filmDistance(depth.read(uint2(id.x,id.y>0u?id.y-1u:0u)));
                float nearU=filmDistance(depth.read(uint2(id.x,min(id.y+1u,lim.y))));
                float lo=min(curDist,min(min(nearL,nearR),min(nearD,nearU)));
                float hi=max(curDist,max(max(nearL,nearR),max(nearD,nearU)));
                float foreground=smoothstep(.28f,.72f,(hi-lo)/max(.08f,curDist));
                // Hold the silhouette guard with camera motion: a still or
                // slowly turning camera already rejects uncovered sky and
                // door frames through the depth test, while thin mullions
                // along a slow turn need their history to stay steady.
                foreground*=smoothstep(.12f,.70f,speed);
                // A moving door bank moves both the frame and the pane
                // reflection behind the fixed glass; drop old radiance
                // there while the leaf is in transit.
                float2 opening=doorCrossing(f.eye.xyz,world,f);
                float doorMove=max(opening.x*doorTransit(f.door.x),opening.y*doorTransit(f.door.y));
                // Material, normal, glass state and foreground edges are
                // hard surface changes; depth confidence keeps its soft
                // blend for the small errors of a moving camera.
                float trust=1.f;
                if(glass!=prevGlass)trust=0.f;
                if(familyJump>0.f)trust=0.f;
                trust*=(1.f-normalEdge)*(1.f-foreground);
                // The spatial floor keeps some history for wind and water
                // when the depth test is merely noisy, but must not revive
                // a surface the depth test has fully rejected.
                bool water=!glass && (group==8u||group==9u);
                float blend=confidence;
                if(still){
                    float base=water?.66f:.19f;
                    blend=mix(base*smoothstep(.16f,.55f,confidence),1.f,confidence);
                }
                blend*=trust;
                float cap=still?.923f:.87f-.29f*smoothstep(1.2f,33.f,speed);
                // Rain transmittance is encoded as a negative offset; glass
                // alpha is positive, so this tightens wet non-glass pixels.
                if(!glass)cap*=1.f-.5f*smoothstep(.012f,.16f,-sample.w);
                // Additive ring-lip alpha is positive on non-glass pixels
                // (rain traces/sheets are negative). Give those arcs a weight
                // between fast streak rejection and stable background so
                // low-contrast rings still resolve without smearing.
                if(!glass && sample.w>0.f)cap=min(cap,.60f);
                if(glass)cap=min(cap,.86f);
                if(water)cap=min(cap,group==8u?.55f:.74f);
                if(!glass && (group==4u||group==5u))cap=min(cap,mix(.82f,.51f,smoothstep(.25f,.94f,f.climate.y)));
                if(glass)cap*=1.f-.451f*smoothstep(1.f,19.f,speed);
                if(doorMove>0.f)cap*=1.f-.82f*doorMove;
                // Reprojection can have matching depth on a pane even when
                // the reflection, a thin rail, or its highlight has moved.
                // Reject stale radiance there, keeping stationary noise
                // integration and the separate tripod path intact.
                float nowY=luminance(c),pastY=luminance(before.rgb);
                float disagreement=abs(nowY-pastY)/(.026f+nowY+pastY);
                float reactive=max(smoothstep(.10f,1.35f,speed),
                                   smoothstep(.48f,1.65f,max(nowY,pastY)));
                float mismatch=smoothstep(.19f,.78f,disagreement);
                cap*=1.f-(.23f+.64f*reactive)*mismatch;
                if(trust>0.f && (still || confidence>0.f)){
                    if(!interior){
                        // The border has no complete spatial footprint.
                        for(int y=-1;y<=1;y++)for(int x=-1;x<=1;x++){
                            uint2 at=uint2(clamp(int2(id)+int2(x,y),int2(0),int2(f.viewport.xy)-1));
                            filmInclude(box,source.read(at).rgb);
                        }
                    }
                    float3 mean=box.sum*(1.f/9.f);
                    float3 sigma=sqrt(abs(box.squares*(1.f/9.f)-mean*mean));
                    float3 radius=(still?2.03f:1.56f)*sigma+.004f+.078f*mean;
                    float3 lower=max(min(c,box.low)-radius*.14f,mean-radius);
                    float3 upper=min(max(c,box.high)+radius*.14f,mean+radius);
                    // Always admit today's sample. Otherwise the moving
                    // variance box can dim the leading pixel of an isolated
                    // light.
                    float3 bounded=clamp(before.rgb,min(c,lower),max(c,upper));
                    c=mix(c,bounded,min(cap,count/(1.f+count))*blend);
                }
            }
        }
    }
    dst.write(half4(half3(c),half(glass ? -currentZ : currentZ)),id);
}

kernel void luminous(constant Frame &f [[buffer(0)]],
    texture2d<float,access::read> scene [[texture(0)]],texture2d<half,access::write> dst [[texture(1)]],
    uint2 id [[thread_position_in_grid]]){
    // Size comes from the source texture, not f.viewport: output-resolution
    // temporal paths run this at a different resolution than the internal
    // render, and the spatial path is unchanged when the two agree.
    uint2 size=uint2(scene.get_width(),scene.get_height());
    float3 sum=0;
    for(uint i=0;i<4;i++){
        uint2 at=min(id*2u+uint2(i&1u,i>>1u),size-1u);
        float3 c=scene.read(at).rgb*f.lens.x;
        float value=max(luminance(c),.56f*max(max(c.x,c.z),c.y));
        // Roll isolated specular peaks gently into the halation budget.
        float inv=1.f/max(2.f,value);
        sum+=c*smoothstep(.41f,1.37f,value)*(3.88f*inv*(1.f-inv));
    }
    dst.write(half4(half3(sum*.25f),1.h),id);
}
// Sensor response from exposure-scaled linear radiance: soft toe, long
// shoulder and hue retention. Kept as one function so the display path and
// a numeric check use the same curve.
inline float3 filmResponse(float3 c,float toeDepth,float chromaToe){
    // Soft toe: quadratic from black (zero slope at 0) joining the linear
    // response with unit slope at .010. It seats the black at .005 linear
    // (~2 display codes) and deepens the bottom ~25 display codes, matching
    // the final target's shadow floor; the black point stays at zero.
    // b26: day toe .008 / night .006 via toeDepth; b25 .010 crushed night
    // near-black (n4 33.9%); night keeps b23 level, day lands in 064 card.
    float3 toe=clamp(c,0.f,toeDepth);
    float3 perChannelToe=max(0.f,c-toeDepth)+toe*toe*(1.f/(2.f*toeDepth));
    // Round52 A46: in low light the fixed per-channel toe subtracts more
    // than a leaf's dim blue channel carries, so B reaches 0 while R/G
    // survive and the leaf turns yellow-green (night/4 leaf pixels: 85% B=0).
    // At night apply the same toe to the peak and scale all channels by it,
    // preserving hue; by day chromaToe=0, so the image is bit-identical.
    float peakInput=max(max(c.x,c.y),c.z);
    float peakToe=clamp(peakInput,0.f,toeDepth);
    float peakOut=max(0.f,peakInput-toeDepth)+peakToe*peakToe*(1.f/(2.f*toeDepth));
    float3 huePreserved=c*(peakOut/max(peakInput,.00001f));
    c=mix(perChannelToe,huePreserved,chromaToe);
    float peak=max(max(c.x,c.y),c.z);
    // Unit slope at a .60 knee, then a long 1-1/(1+t) shoulder. The old
    // t*(1+.5t) tail reached .998 by c=8, flattening cloud breaks, orange
    // lampshades and pool glints into white. This tail spreads c=2..16
    // over ~.08 linear (roughly ten display codes) while staying monotonic
    // and asymptotic to sensor white. The monotonic channel curve also
    // supplies the peak for hue retention.
    float3 t=max(0.f,c-.60f)*(1.f/.40f);
    float3 perChannel=min(c,.60f)+.40f*(1.f-1.f/(1.f+t));
    float response=max(max(perChannel.x,perChannel.y),perChannel.z);
    // Scale the unclipped colour to the compressed peak so hue and
    // saturation of each practical survive. Keep more of it through bright
    // practicals (cloud gaps, orange shades, pool reflections) and fade to
    // sensor white only for genuinely overexposed light.
    float3 chroma=c*(response/max(peak,.00001f));
    return mix(perChannel,chroma,.46f*(1.f-smoothstep(5.f,12.f,peak)));
}
kernel void develop(constant Frame &f [[buffer(0)]],
    texture2d<float,access::read> scene [[texture(0)]],texture2d<float> scatter [[texture(1)]],
    texture2d<float,access::write> dst [[texture(2)]],uint2 id [[thread_position_in_grid]]){
    // As in luminous, take the pixel grid from the source texture so an
    // output-resolution temporal path can reuse develop unchanged.
    uint2 size=uint2(scene.get_width(),scene.get_height());
    if(any(id>=size))return;
    float2 inv=1.f/float2(size);
    float2 uv=(float2(id)+.5f)*inv;
    float3 c=scene.read(id).rgb;
    float scale=clamp(log2(float(size.y)/1080.f),-.9f,1.61f);
    float3 bloom=0.f;
    // Integrate levels at shifted tangential positions to hide the square
    // pixel lattice of coarse mips in isolated warm lamps.
    for(int j=0;j<5;j++){
        float lod=scale+.51f+1.219f*float(j);
        float2 o=inv*exp2(lod)*1.29f;
        float3 s=scatter.sample(clampFilter,uv+o*float2(.39,.78),level(lod)).rgb
          +scatter.sample(clampFilter,uv+o*float2(-.78,.39),level(lod)).rgb
          +scatter.sample(clampFilter,uv+o*float2(.78,-.39),level(lod)).rgb
          +scatter.sample(clampFilter,uv+o*float2(-.39,-.78),level(lod)).rgb;
        bloom+=s*(.0094f-.00089f*j);
    }
    c=(c*f.lens.x+bloom)*(1.f-.102f*dot(uv-.5f,uv-.5f));
    // Imaging trim for the final target (round50 A27; see a27-film-audit.md).
    // Rollback-able constants: +0.21 EV exposure, the seated train above,
    // and a luminance-weighted print chroma boost that leans on shadows and
    // midtones and rolls off toward white so cloud gaps, orange lampshades
    // and pool glints keep their hue. Luma-preserving, no spatial masks.
    constexpr float printExposure=1.10f;
    constexpr float printSaturation=.17f;
    constexpr float printShadowSaturation=.06f;
    float toeDepth=mix(.006f,.007f,smoothstep(.15f,.55f,f.climate.z));
    float night=1.f-smoothstep(.10f,.30f,f.climate.z);
    c=displaySRGB(saturate(filmResponse(c*printExposure,toeDepth,night)));
    float lum=luminance(c);
    float chroma=1.f+(printSaturation*(1.f-smoothstep(.55f,.92f,lum))
                    +printShadowSaturation*(1.f-smoothstep(.10f,.35f,lum)))
                    *(1.f-.75f*night);
    c=float3(lum)+(c-float3(lum))*chroma;
    float maxChannel=max(c.x,max(c.y,c.z));
    if(maxChannel>.985f){
        float k=(.995f-lum)/max(maxChannel-lum,1e-4f);
        c=float3(lum)+(c-float3(lum))*k;
    }
    c=saturate(c);
    c+=(hash21(float2(id))-.5f)/255.f;
    dst.write(float4(c,1),id);
}
