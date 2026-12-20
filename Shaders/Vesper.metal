#include <metal_stdlib>
using namespace metal;

// Display-referred pigments. We keep values above paper white for the halation pass.
struct Frame {
    float2 resolution;
    float width, time;
    float2 lean;
    float night, eclipse;
    float flash, energy;
};
struct Vertex {
    float4 color;
    float2 p, uv;
    float mode, aux;
};
struct Raster {
    float4 position [[position]];
    float2 uv;
};
struct Paint {
    float4 position [[position]];
    float4 color;
    float2 p, uv;
    float mode, aux;
};
float4 koiPaint(float4 color, float2 uv, float mode, float aux, float2 p, float time);

vertex Raster plane(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return {float4(uv * float2(2,-2) + float2(-1,1),0,1),uv};
}

float3 atDusk(float3 pigment, float n);
vertex Paint brush(uint i [[vertex_id]], device const Vertex* v [[buffer(0)]],
                   constant Frame& f [[buffer(1)]], constant uint& land [[buffer(2)]]) {
    Vertex a = v[i];
    float2 p = a.p;
    if (land) p += float2(f.lean.x * (2 + 19*a.aux), 0);
    if (land) a.color.rgb = atDusk(a.color.rgb,f.night);
    float2 ndc = p * float2(2/f.width,-0.002) + float2(-1,1);
    return {float4(ndc,0,1),a.color,p,a.uv,a.mode,a.aux};
}
fragment float4 pigment(Paint a [[stage_in]], constant Frame& f [[buffer(0)]]) {
    float4 c = a.color;
    float2 uv = a.uv;
    if (a.mode >= 9.5) c = koiPaint(c, uv, a.mode, a.aux, a.p, f.time);
    else if (a.mode > 0.5) {
        float r2 = dot(uv,uv);
        if (a.mode < 1.5) c.a *= pow(saturate(1-r2), 3.0);
        else if (a.mode < 2.5) c.a *= 1-smoothstep(0.54,1.,r2);
        else if (a.mode < 3.5) {
            float2 k = sqrt(abs(uv));
            c.a *= saturate(1.45 - 1.55 * (k.x + k.y)) + 0.32*pow(saturate(1-r2),6.);
        } else if (a.mode < 4.5) {
            c.a *= saturate((1.-abs(uv.y))*2.);
        } else if (a.mode < 5.5) {
            // Folded paper lantern. Raised ribs and ink caps around a hot core.
            float2 q = abs(uv);
            float edge = max(q.x + 0.22*q.y*q.y, q.y);
            c.a *= 1.-smoothstep(.89,1.,edge);
            c.rgb *= (1. - 0.38*r2 + 0.06*cos(uv.y*28.)) * (1.-.85*smoothstep(.74,.83,q.y));
            c.rgb += float3(.8,.75,.32)*pow(saturate(1.-r2),3.);
        }
    }
    return float4(c.rgb, saturate(c.a));
}

constexpr sampler smoothRepeat(coord::normalized, address::repeat, filter::linear);
constexpr sampler edge(coord::normalized, address::clamp_to_edge, filter::linear);
float speck(float2 p) {
    float3 q = fract(p.xyx * float3(.1031,.1030,.0973));
    q += dot(q,q.yzx + 33.33);
    return fract((q.x+q.y)*q.z);
}
float ink(texture2d<float> grain, float2 p) {
    float2 i = floor(p), b = fract(p);
    return grain.sample(smoothRepeat,(i + b*b*(3.-2.*b)+.5)/256.).r;
}
float plume(texture2d<float> grain, float2 p) {
    float sum = 0;
    float2x2 rot = float2x2(1.72,1.23,-1.23,1.72);
    float w = .51;
    for (int i=0; i<6; ++i) {
        sum += ink(grain,p)*w;
        p = rot*p + 42.;
        w *= .5;
    }
    return sum;
}
float stars(float2 p, float time, float s) {
    float2 cell = floor(p/s);
    float r = speck(cell);
    float2 d = (fract(p/s) - .15 - .7*float2(speck(cell+12.),speck(cell+34.)))*s;
    float tw = .64 + .36*sin(time*(.75 + r) + r*500.);
    float d2 = dot(d,d);
    return tw * pow(r,6.) * (exp(-d2*1.65) + .15*exp(-d2*.072));
}
float3 gildedCloud(texture2d<float> g, float2 p, float2 sun, float3 original, float t, float layer, float n) {
    float2 q = float2(p.x*.0029,p.y*.0071) * (1.+layer*.74);
    q += float2(-t*(.013+layer*.025),layer*36.5);
    float up = p.y*.001;
    float d = length(p - sun);
    float mass = plume(g,q);
    // Banks rise at the edges. The eye of the sky remains open.
    float threshold = .56 + .1*layer + .13*saturate((260.-p.y)/230.)
        + .16*saturate(1.-d/420.) - .12*smoothstep(330.,630.,p.y);
    float h = mass - threshold;
    float density = smoothstep(-.016,.015,h);
    float edgeLight = exp(-abs(h)*22.);
    float hot = saturate(1.-d/790.);
    float3 lit = mix(float3(.80,.53,.62),float3(1.32,.91,.55),hot);
    float3 shade = mix(float3(.17,.16,.36),float3(.93,.43,.49),smoothstep(.08,.60,up));
    shade += float3(.14,.09,.10)*hot;
    float3 cloud = mix(shade,lit,edgeLight*.78+hot*.16);
    cloud = mix(cloud, float3(.037,.074,.165) + edgeLight*float3(.035,.062,.12),n);
    float alpha = .69 - layer*.18;
    return mix(original,cloud,alpha*density);
}
fragment float4 firmament(Raster a [[stage_in]], constant Frame& f [[buffer(0)]],
                           texture2d<float> g [[texture(0)]]) {
    float2 p = a.uv*float2(f.width,1000.);
    float t=f.time, n=f.night;
    float2 sun=float2(f.width*.68,464.)+f.lean*4.;
    float2 v=p-sun;
    float d=length(v), y=a.uv.y;
    float3 sky=mix(float3(.045,.095,.245),float3(.40,.34,.59),smoothstep(-.055,.34,y));
    sky=mix(sky,float3(.95,.48,.52),smoothstep(.23,.49,y));
    sky=mix(sky,float3(1.1,.87,.59),smoothstep(.43,.68,y));
    float3 dark=mix(float3(.018,.026,.095),float3(.098,.215,.36),smoothstep(0.,.64,y));
    dark+=float3(.16,.07,.13)*smoothstep(.39,.70,y);
    sky=mix(sky,dark,n);
    float air=plume(g,p*float2(.002,.008)-float2(.011*t,.001*t));
    sky+=(air-.48)*float3(.17,.115,.15);
    sky+=float3(.99,.53,.12)*exp(-d*.0043)*(1.-.92*n);
    sky+=float3(.07,.13,.25)*n*exp(-d*.004);
    float s=stars(p+f.lean*2.,t,29.)+stars(p*1.6+f.lean*3.,t,14.)*.6;
    sky += (s + .03*air)*max(n,1.-smoothstep(.0,.37,y))*float3(1.15,1.18,1.);
    float2 u=p*.001;
    for (int j=0; j<2; ++j) {
        float x = u.x + .28*j + t*.009;
        float fold = sin(x*5.1+t*.12)+.58*sin(9.3*x - .21*t);
        float w = u.y - .28 - .072*fold - .12*j;
        float curtain = ink(g,float2(x*130.-w*18.,t*.14))*.36 + .55;
        float intensity = exp(-abs(w)*9.) * (1.-smoothstep(-.025,.008,w)) * curtain;
        sky += mix(float3(.03,.60,.50),float3(.47,.22,.73),.5+.5*sin(x*6.2+t*.26))
               *intensity*n*(.65+.24*fold);
    }
    float ang = atan2(v.y,v.x);
    float sunR = min(117.,f.width*.096);
    float radius = d-sunR;
    float broad = exp(-abs(radius)*.018);
    float rays = .6+.2*sin(ang*69.+t*.62)+.22*sin(ang*29.-t*.74);
    sky += float3(.85,.53,.21)*broad*(.22+.46*f.eclipse*rays);
    sky += float3(.88,.65,.28)*exp(-abs(radius)*.35)*(.32+f.eclipse);
    float rings=abs(fract((radius+2.)/32.)-.5);
    sky+=float3(.95,.58,.25)*(1.-smoothstep(.001,.035,rings))*.29*step(0.,radius)*saturate(1.-radius/116.);
    float3 disk=mix(float3(1.37,1.19,.80),float3(1.27,.81,.47),smoothstep(-sunR,sunR,v.y));
    disk+=(air-.45)*.17;
    sky=mix(sky,disk,1.-smoothstep(-.75,.75,radius));
    float mask = length(v - float2(1.,-.23)*sunR*2.11*(1.-f.eclipse)) - sunR*.974;
    float behind = (1.-smoothstep(-.75,.75,mask)) * smoothstep(.0,.25,f.eclipse);
    sky=mix(sky,float3(.024,.029,.084)+.11*air*float3(.3,.4,.6),behind);
    sky=gildedCloud(g,p+f.lean*5.,sun,sky,t,0.,n);
    sky=gildedCloud(g,p+f.lean*9.,sun,sky,t,1.,n);
    float streak = plume(g,float2(.003*p.x-.028*t,.065*p.y));
    sky+=smoothstep(.66,.79,streak)*float3(.85,.59,.34)*.32*smoothstep(.2,.6,y)*(1.-.9*n);
    return float4(sky,1);
}
float3 atDusk(float3 pigment, float n) {
    float light = smoothstep(.54,1.08,pigment.r - .26*pigment.b)*smoothstep(.89,1.18,pigment.r);
    float3 tone = pigment * float3(.25,.42,.62) + float3(.0,.008,.025);
    return mix(pigment,mix(tone,pigment,light),n);
}
fragment float4 lake(Raster a [[stage_in]], constant Frame& f [[buffer(0)]],
                     texture2d<float> land [[texture(0)]], texture2d<float> g [[texture(1)]]) {
    float2 uv = a.uv;
    float z = uv.y-.815;
    if (z<0) return land.sample(edge,uv);
    float t = f.time;
    float x = uv.x*f.width;
    float2 q=float2(x*.026,z*665.);
    float ripple = ink(g,q-float2(t*.51,t*1.38)) + .58*ink(g,q*2.37+float2(-t*.93,t*1.3))-.79;
    float swell = ink(g,float2(x*.011,z*120.-t*.7))-.5;
    float amount = .004+z*.16;
    float2 r=float2(uv.x + ripple*amount*.64,.815-z*1.7+amount*(ripple*1.3+swell));
    float3 ref=land.sample(edge,float2(r.x,min(.814,r.y))).rgb;
    float3 water=mix(ref,float3(.023,.066,.15),.32+z*2.45);
    float glint=exp(-abs((uv.x-.68)*f.width+90.*ripple)/(18.+560.*z));
    float glitter=smoothstep(.28,.65,ripple+.21*swell);
    water+=float3(1.25,.69,.28)*glint*(.09+1.42*glitter)*(1.-.58*f.night);
    water+=float3(.25,.22,.34)*glitter*.45;
    return float4(water,1);
}
fragment float4 diffusion(Raster a [[stage_in]], constant Frame& f [[buffer(0)]],
                         texture2d<float> src [[texture(0)]], constant float2& axis [[buffer(1)]]) {
    float3 c=0;
    for (int i=-6; i<=6; ++i) {
        float3 s=src.sample(edge,a.uv+axis*float(i)).rgb;
        if (axis.y==0.) s=max(float3(0),s-.77);
        c+=s*exp(-.063*float(i*i));
    }
    return float4(c*.145,1);
}
fragment float4 printwork(Raster a [[stage_in]], constant Frame& f [[buffer(0)]],
                         texture2d<float> src [[texture(0)]], texture2d<float> glow [[texture(1)]]) {
    float2 uv=a.uv;
    float3 col=src.sample(edge,uv).rgb;
    col+=glow.sample(edge,uv).rgb*.54;
    float2 d=(uv-.5)*float2(1.1,1.);
    col*=1.-.47*dot(d,d);
    col*=1.-.28*smoothstep(.84,1.,uv.y);
    col+=float3(1.,.8,.55)*f.flash*.16;
    float luma=dot(col,float3(.22,.68,.1));
    col=mix(float3(luma),col,1.06);
    col=col*.985+.008;
    float paper=speck(floor(a.position.xy))-.5;
    col+=paper*.032;
    return float4(col,1.);
}
