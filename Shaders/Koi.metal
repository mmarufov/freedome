// All coordinates in this material are attached to the animated skin.
// Body x and local radius are measured in fish lengths. Fin UVs are ray length
// and index. Pigment masks, the eye, and the scallops are analytic.
struct KoiDye {
    float3 pearl, shade, pigment, lacquer, silk;
};

inline KoiDye koiDye(float kind) {
    if (kind < 0.5) return {float3(1.05,.965,.852), float3(.54,.32,.415), float3(1.05,.196,.062), float3(.42,.026,.074), float3(1.13,.457,.165)};
    if (kind < 1.5) return {float3(.76,1.13,1.02), float3(.072,.36,.43), float3(.008,.772,.68), float3(.008,.083,.19), float3(.11,.87,.95)};
    if (kind < 2.5) return {float3(1.1,.864,1.0), float3(.415,.222,.55), float3(1.03,.22,.549), float3(.283,.045,.353), float3(.769,.382,1.04)};
    if (kind < 3.5) return {float3(.293,.404,.75), float3(.048,.039,.18), float3(.105,.13,.31), float3(.016,.011,.083), float3(.369,.514,1.17)};
    return {float3(1.23,.78,.065), float3(.635,.154,.053), float3(1.14,.254,.023), float3(.39,.054,.023), float3(1.22,.532,.028)};
}

inline float koiHash(float2 p) {
    float3 x = fract(p.xyx * float3(.1031,.1030,.0973));
    x += dot(x,x.yzx+33.33);
    return fract((x.x+x.y)*x.z);
}

inline float koiGrain(float2 p) {
    float2 a = floor(p), f = fract(p);
    f = f*f*(3.0-2.0*f);
    return mix(mix(koiHash(a),koiHash(a+float2(1,0)),f.x),
               mix(koiHash(a+float2(0,1)),koiHash(a+float2(1,1)),f.x),f.y);
}

inline float koiLine(float d, float thickness, float pixel) {
    return 1.0-smoothstep(max(0.0,thickness-pixel),thickness+pixel,abs(d));
}
inline float koiFill(float d, float pixel) {
    return 1.0-smoothstep(-pixel,pixel,d);
}
inline float koiSpot(float2 q, float x, float y, float r, float squeeze) {
    return length((q-float2(x,y))*float2(squeeze,1))-r;
}

inline float3 koiEye(float3 rgb, float2 e, float2 light, float px, float3 gold, float3 ink, KoiDye dye) {
    // Lacquered eye with a gold socket, shadowed upper lid, a dark pupil and
    // two reflections. Keep the catchlight legible on smaller performers.
    e *= light;
    float r = length(e*float2(.956,1.09));
    float hot = saturate(.45+e.y*43);
    rgb *= 1-.55*koiFill(r-.0138,.007);
    rgb = mix(rgb,mix(ink,gold,hot),koiFill(r-.0145,px));
    rgb = mix(rgb,gold,koiLine(r-.0131,.0011,px)*(.58+.42*hot));
    rgb = mix(rgb,ink,koiFill(r-.0119,px));
    rgb = mix(rgb,mix(dye.lacquer,gold,hot),koiFill(r-.0103,px));
    rgb = mix(rgb,float3(.028,.022,.071),koiFill(length(e+float2(.0014,.00085))-.00835,px));
    rgb += gold*.37*koiLine(r-.0079,.00086,px)*saturate(e.y*122);
    rgb += float3(1.34,1.4,1.32)*koiFill(length(e+float2(.0042,.0046))-.003,px);
    rgb += float3(1.1,.95,.86)*koiFill(length(e-float2(.004,-.001))-.0013,px);
    return rgb;
}

inline float3 koiFace(float3 rgb, float2 q, float px, float3 gold, float3 ink, KoiDye dye, float roll, float bank) {
    float x=q.x,y=q.y;
    // Crescent operculum and its doubled, burnished edge
    float h = y+0.019*roll;
    float gill = x - 0.136 + h*h*5.9;
    float cut = smoothstep(-.057,-.012,y*roll)*(1-smoothstep(.044,.070,y*roll));
    rgb *= 1 - cut*.44*koiLine(gill-.002,.004,.008);
    rgb = mix(rgb,ink,cut*.66*koiLine(gill,.0013,px));
    rgb = mix(rgb,gold,cut*koiLine(gill+.0026,.0012,px));
    rgb = mix(rgb,gold,cut*.65*koiLine(gill+.0082,.00055,px));
    float inner = x-.107 + (y+.021*roll)*(y+.021*roll)*6.7;
    rgb = mix(rgb,dye.shade,cut*.5*koiLine(inner,.0009,px));
    rgb += gold*cut*.26*koiLine(inner+.002,.0014,px);

    // The lips, cheek and nares follow the same deformed surface as the scales.
    float mouth = y-roll*(.0037 + .009*sin(min(1.0,x*27)*1.7));
    float lip = (1-smoothstep(.018,.034,x))*(1-bank*.84);
    rgb = mix(rgb,dye.lacquer,.49*lip*koiLine(mouth,.0048,px+.003));
    rgb = mix(rgb,ink,.8*lip*koiLine(mouth,.0011,px));
    rgb += gold*.48*lip*koiLine(mouth+.0033*roll,.0016,px);
    float nare = length((q-float2(.026,-.0118*roll))*float2(.71,1));
    rgb = mix(rgb,ink,.61*koiFill(nare-.0028,px));
    rgb = mix(rgb,gold,koiLine(nare-.0039,.00085,px));
    float blush = length((q-float2(.080,.022*roll))*float2(.76,1));
    rgb = mix(rgb,dye.pigment,.36*(1-smoothstep(0.0,.037,blush)));

    for (int count = -1; count <= 1; count += 2) {
        float side = float(count);
        float facing = side*roll + .37*bank;
        if (facing <= 0) continue;
        float2 e = q-float2(.057,side*.042*bank-.014*roll);
        float2 light = float2(1,side*(1+.55*bank));
        float3 eye = koiEye(rgb,e,light,px,gold,ink,dye);
        rgb = mix(rgb,eye,smoothstep(.0,.32,facing));
    }
    return rgb;
}

// Each marking lives in the same rotating coordinates as the pigment. These
// small inlaid blossoms remain attached to the flanks during a bank.
inline float3 koiBlossom(float3 rgb, float2 q, float r, float px, float3 gold) {
    float a = atan2(q.y,q.x);
    float petal = r*(.85+.15*sin(5.0*a));
    float d = length(q);
    rgb = mix(rgb,float3(1.15,.71,.79),.89*koiFill(d-petal,px));
    rgb = mix(rgb,float3(.92,.094,.39),.85*koiFill(d-.63*petal,px));
    return mix(rgb,gold,koiFill(d-.22*r,px));
}

inline float4 koiBody(float4 attr, float2 q, float kind, KoiDye dye) {
    float3 gold = float3(1.32,.92,.402), ink=float3(.05,.037,.095);
    float z=attr.x, roll=attr.y, bank=sqrt(saturate(1-roll*roll));
    float radius=q.y;
    q.y *= z;
    float x=q.x, y=q.y;
    float azimuth = y*roll-radius*bank*sqrt(saturate(1-z*z));
    float2 skin=float2(x,azimuth);
    float px=max(.00012,0.58*max(fwidth(x),fwidth(y)));
    float rnd = koiGrain(skin*54+kind*11.0)-.5;
    float dab = koiGrain(skin*122+kind*11.0)-.5;
    float tooth = (koiGrain(q*285)-.5)*(1-smoothstep(.0009,.0031,px));
    float rough = .023*rnd + .011*dab+.005*tooth;
    float arc = sqrt(saturate(1-z*z));
    float radiance = saturate(.23 + arc*.72 - z*.29*roll);
    float3 pearl = mix(dye.shade,dye.pearl,radiance);
    float3 red = mix(dye.lacquer,dye.pigment,radiance);
    float2 p = skin + float2(.011*sin(3.6*kind+29*azimuth),.012*sin(kind*3.3+24*x));
    float hi = koiSpot(skin,.085,-.054,.037,.91);
    hi = min(hi,koiSpot(p,.175,-.042,.045,.81));
    hi = min(hi,koiSpot(p,.199,-.014,.043,1.05));
    hi = min(hi,koiSpot(p,.261,-.054,.036,1.01));
    hi = min(hi,koiSpot(p,.326,.007,.041,.81));
    hi = min(hi,koiSpot(p,.356,-.035,.033,.88));
    hi = min(hi,koiSpot(p,.459,-.011,.032,.71));
    hi = min(hi,koiSpot(p,.535,.008,.018,.98));
    float sumi = min(koiSpot(p,.152,.026,.023,.77),koiSpot(p,.277,-.016,.021,1));
    sumi = min(sumi,koiSpot(p,.386,.031,.019,.79));
    sumi = min(sumi,koiSpot(p,.421,-.041,.022,.82));
    sumi = min(sumi,koiSpot(p,.503,-.023,.011,.72));
    sumi = min(sumi,koiSpot(skin,.108,-.044,.015,.82));
    if (kind > .5 && kind < 1.5) {
        // Dark jade lateral stripe with a fine gold seam.
        float stripe = p.y+.009*sin(47*p.x);
        hi = stripe-.036;
        sumi = abs(stripe+.022)-.012;
        sumi = max(sumi,.111-x);
        ink = float3(.012,.089,.185);
    } else if (kind > 1.5 && kind < 2.5) {
        hi = min(hi,p.y+.028*sin(22*p.x));
        sumi = min(koiSpot(p,.182,.0,.037,.63),koiSpot(p,.328,-.018,.030,.76));
        ink = float3(.188,.047,.337);
    } else if (kind > 3.5) {
        hi = sin(51.0*x+.66*cos(y*46.0))*.025+p.y*.41;
        sumi = min(koiSpot(p,.253,-.056,.018,.94),koiSpot(p,.417,-.011,.013,1.07));
        pearl = mix(pearl,float3(1.16,.92,.58),smoothstep(.4,.55,x)*.66);
    }
    hi += rough;
    sumi += rough;
    float3 rgb = mix(pearl,red,koiFill(hi,px+.001));
    rgb = mix(rgb, ink+arc*dye.shade*.11, koiFill(sumi,px));
    rgb += gold*koiLine(hi,.00085,px)*.43*smoothstep(-.27,.18,dab);
    rgb += gold*koiLine(sumi,.00087,px)*.53*smoothstep(-.07,.14,rnd);
    rgb *= 1 + .12*rnd+.09*dab+.055*tooth;

    // Overlapping scale rows. Wrap the pattern around the cylindrical flank,
    // stagger the next row and follow a curved lateral line.
    float available = smoothstep(.095,.153,x) * (1-smoothstep(.53,.59,x));
    float size = 1 + .26*smoothstep(.36,.58,x);
    float2 cell = float2((x - .006*z*z) * 50, (y-.005*sin(x*11))*(1+.22*z*z)*57*size);
    cell.x -= (x-.36)*(-8*smoothstep(.36,.58,x));
    float row = floor(cell.y+.5);
    cell.x += row*.5;
    float shift = floor(cell.x);
    float seed = koiHash(float2(shift,row));
    float2 v = cell - float2(shift,row);
    float border = (1.0-v.x) - .445 + sqrt(max(.0,.446-v.y*v.y)) - .223;
    float dist = fract(border+.5)-.5;
    float blur = 50.0*px;
    float fine = 1-smoothstep(.075,.38,blur);
    float relief = cos((dist-.16)*6.283);
    float luminous = .33 + .58*pow(saturate(1.0-abs(z+.39*roll)),3.0);
    rgb *= 1 + available*fine*((seed-.5)*.132 + .080*relief - .235*koiLine(dist+.058,.052,blur));
    rgb += available*fine*gold*(.09+.33*seed)*(.48+.65*luminous)*koiLine(dist,.030,blur);
    rgb += available*fine*gold*.105*koiLine(dist-.144,.013,blur);
    float gleam = pow(saturate(.5+.5*cos(x*28+row*.36-attr.z*1.27)),7.0);
    rgb += gold*available*(.15+.78*gleam)*koiLine(dist-.024,.05,blur)*smoothstep(.69,.93,seed)*fine;
    rgb += gold*available*.7*koiFill(length(v-float2(.73,.14))-.079,blur)*smoothstep(.66,.82,seed)*fine;
    rgb += .109*dye.pearl*pow(saturate(1.0-abs(z+.49*roll)),5.0);
    if (kind > 1.5 && kind < 2.5) {
        rgb = koiBlossom(rgb,skin-float2(.191,-.008),.028,px,gold);
        rgb = koiBlossom(rgb,skin-float2(.226,-.032),.014,px,gold);
        rgb = koiBlossom(rgb,skin-float2(.323,-.018),.017,px,gold);
    } else if (kind > 2.5 && kind < 3.5) {
        // A crescent above a scattered field of four-pointed stars.
        float moon = koiSpot(skin,.202,-.018,.034,1.);
        float hollow = koiSpot(skin,.218,-.028,.032,1.);
        rgb = mix(rgb,gold,koiFill(max(moon,-hollow),px));
        float2 spark = abs(v-float2(.53,.02));
        float star = saturate(1.45-1.47*(sqrt(spark.x)+sqrt(spark.y)));
        rgb += gold*(1.4+gleam)*available*star*smoothstep(.84,.932,seed);
    }
    if(x<.154) rgb = koiFace(rgb,q,px,gold,ink,dye,roll,bank);

    // Edge light and gilt dust.
    float rim = abs(z);
    float rw = max(.002, fwidth(z)*.58);
    rgb *= 1-.13*koiLine(rim-.920,.016,rw+.025);
    rgb = mix(rgb, float3(1.12,.556,.22), koiLine(rim-.974,.021,rw)*.78);
    rgb += gold*.34*koiLine(rim-.983,.010,rw);
    rgb += gold*.63*smoothstep(.36,.47,tooth)*smoothstep(-.19,.11,dab);
    float alpha = attr.a * (1.0-smoothstep(.550,.604,x)) * koiFill(rim-1.0,rw);
    return float4(rgb, alpha);
}

inline float4 koiSilk(float4 attr, float2 uv, float mode, KoiDye dye) {
    float u=uv.x, v=uv.y, t=attr.y, beat=attr.z;
    float3 gold=float3(1.34,.946,.457);
    float rays = mode < 11.5 ? 19 : 13;
    float bend = (1-v)*v*sin(t*5.1 - beat + 4.2*v);
    float band = v*rays + bend*.69;
    float stripe = fract(band+.5)-.5;
    float seed = koiHash(float2(floor(band+.5),mode));
    float aa = max(.005,.5*fwidth(band));
    float pw = max(.0008,.5*fwidth(u));
    float fringe = .5+.5*cos(6.283*band);
    float fold = .5+.5*sin(1.28*band+2.3*t+.42*sin(beat-t*6.5));
    float flare = .5+.5*sin(beat*1.2-t*6+v*1.8);
    float cloud = koiGrain(float2(13*t,5*v))-.5;
    float end = u-.027*sin(15*v)+cloud*.088;
    float transition = smoothstep(.10,.91,end);
    float3 tone = mix(dye.pigment,dye.silk,v);
    float3 rgb = mix(dye.lacquer,tone,.50+.50*fold);
    rgb = mix(rgb,dye.pearl,.035+.73*transition+.14*fold);
    float mantle = smoothstep(.51,.93,v)*smoothstep(.03,.49,end);
    rgb = mix(rgb,tone,.89*mantle);
    rgb *= .80 + .18*fold+.19*fringe+.13*cloud;
    float mainRay = koiLine(stripe,.044,aa);
    float fineRay = koiLine(fract(3*band+.5)-.5,.056,aa*3)*(1-smoothstep(.08,.29,aa));
    float glint = .52+.48*sin(beat - t*9.2 + band*.62);
    float strength = .36+.40*seed+.24*glint;
    rgb += (.14+.195*flare)*gold*mainRay*strength;
    rgb += (.13+.10*fold)*dye.pearl*fineRay*strength;
    rgb += .18*dye.pearl*fold*fold*flare;
    // Scalloped silk hems and gilded water drops along the longer rays.
    float cut = (1-fringe)*.013 + .017*(1.0-cos(v*31.416));
    float limit = 1.0-u-cut;
    float edge = koiLine(1-v,.012,aa/rays);
    float tip = koiLine(limit,.005,pw);
    float etch = koiLine(1-v-.043,.0037,aa/rays);
    float drop = length(float2(stripe,(u-.58-.28*seed)*14));
    float bead = koiFill(drop-.165,aa)*smoothstep(.15,.52,v);
    rgb += gold*bead*(.34+.96*glint);
    rgb = mix(rgb,gold,saturate(edge*.9+etch*.66+tip*.80));
    rgb += gold*.26*glint*(edge+tip);
    float alpha = (.79-.44*u) + .17*fold + .14*fringe + .13*mantle;
    alpha += mainRay*.25*strength + fineRay*.069;
    alpha += .32*edge + .21*tip + .18*etch + .28*bead;
    return float4(rgb,attr.a*saturate(alpha)*smoothstep(-pw,pw,limit));
}

float4 koiPaint(float4 color, float2 uv, float mode, float aux, float2 p, float time) {
    KoiDye dye=koiDye(aux);
    if(mode<10.5) return koiBody(color,uv,aux,dye);
    if(mode<14.5) return koiSilk(color,uv,mode,dye);
    float pulse=.5+.5*cos(uv.x*8-color.z);
    float3 gilt=mix(float3(1.30,.647,.21),float3(1.17,1.08,.72),pulse);
    return float4(gilt,color.a*(1-smoothstep(.15,1.0,abs(uv.y)))*(1-.67*pow(uv.x,4.0)));
}
