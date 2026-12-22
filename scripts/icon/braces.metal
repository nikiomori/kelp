// Kelp's app icon as a scene: the distance to its surfaces (mapS), its colors and light, and a path tracer whose rays
// scatter inside the blades as in a clear gel. x and y run from -1 to 1 over the 1024-point canvas. scripts/icon.sh
#include <metal_stdlib>
using namespace metal;
struct U { uint w,h,frame; };
struct Hit { float d; int id; };
static uint pcg(thread uint &s){ s=s*747796405u+2891336453u; uint w=((s>>((s>>28u)+4u))^s)*277803737u; return (w>>22u)^w; }
static float rnd(thread uint &s){ return float(pcg(s)>>8)/16777216.0; }
static float smin(float a,float b,float k){ float h=max(k-abs(a-b),0.0)/k; return min(a,b)-h*h*k*0.25; }
static float box(float3 p,float3 b,float r){ float3 q=abs(p)-b+r; return length(max(q,0.0))+min(max(q.x,max(q.y,q.z)),0.0)-r; }
// Half a brace, from its nib to its tip: x, y, and the length so far. The other three halves mirror it.
constant float3 PT[85]={float3(0.6400f,0.0000f,0.0000f),float3(0.6302f,0.0026f,0.0102f),float3(0.6206f,0.0052f,0.0201f),float3(0.6114f,0.0081f,0.0297f),float3(0.6026f,0.0110f,0.0391f),float3(0.5940f,0.0142f,0.0482f),float3(0.5857f,0.0175f,0.0571f),float3(0.5777f,0.0210f,0.0658f),float3(0.5701f,0.0246f,0.0743f),float3(0.5627f,0.0285f,0.0826f),float3(0.5556f,0.0326f,0.0908f),float3(0.5488f,0.0369f,0.0989f),float3(0.5423f,0.0415f,0.1068f),float3(0.5361f,0.0463f,0.1147f),float3(0.5301f,0.0513f,0.1225f),float3(0.5244f,0.0567f,0.1303f),float3(0.5190f,0.0623f,0.1381f),float3(0.5139f,0.0682f,0.1459f),float3(0.5090f,0.0744f,0.1538f),float3(0.5044f,0.0809f,0.1618f),float3(0.5000f,0.0877f,0.1699f),float3(0.4959f,0.0949f,0.1781f),float3(0.4920f,0.1024f,0.1866f),float3(0.4884f,0.1103f,0.1953f),float3(0.4850f,0.1185f,0.2042f),float3(0.4819f,0.1271f,0.2133f),float3(0.4790f,0.1361f,0.2228f),float3(0.4763f,0.1455f,0.2326f),float3(0.4739f,0.1554f,0.2427f),float3(0.4716f,0.1656f,0.2532f),float3(0.4696f,0.1763f,0.2640f),float3(0.4678f,0.1874f,0.2753f),float3(0.4663f,0.1990f,0.2870f),float3(0.4649f,0.2110f,0.2991f),float3(0.4637f,0.2235f,0.3116f),float3(0.4628f,0.2365f,0.3247f),float3(0.4620f,0.2500f,0.3382f),float3(0.4613f,0.2649f,0.3531f),float3(0.4605f,0.2795f,0.3678f),float3(0.4596f,0.2939f,0.3822f),float3(0.4585f,0.3081f,0.3964f),float3(0.4573f,0.3220f,0.4104f),float3(0.4560f,0.3357f,0.4241f),float3(0.4545f,0.3491f,0.4376f),float3(0.4528f,0.3623f,0.4509f),float3(0.4509f,0.3752f,0.4640f),float3(0.4489f,0.3879f,0.4768f),float3(0.4466f,0.4003f,0.4894f),float3(0.4442f,0.4124f,0.5018f),float3(0.4415f,0.4243f,0.5140f),float3(0.4387f,0.4359f,0.5259f),float3(0.4356f,0.4473f,0.5377f),float3(0.4322f,0.4583f,0.5492f),float3(0.4286f,0.4691f,0.5606f),float3(0.4248f,0.4797f,0.5718f),float3(0.4207f,0.4899f,0.5829f),float3(0.4163f,0.4999f,0.5937f),float3(0.4117f,0.5096f,0.6045f),float3(0.4068f,0.5189f,0.6151f),float3(0.4015f,0.5281f,0.6256f),float3(0.3960f,0.5369f,0.6360f),float3(0.3902f,0.5454f,0.6463f),float3(0.3840f,0.5536f,0.6566f),float3(0.3775f,0.5616f,0.6669f),float3(0.3707f,0.5692f,0.6771f),float3(0.3635f,0.5765f,0.6874f),float3(0.3559f,0.5835f,0.6977f),float3(0.3480f,0.5903f,0.7080f),float3(0.3398f,0.5967f,0.7185f),float3(0.3311f,0.6028f,0.7291f),float3(0.3221f,0.6085f,0.7398f),float3(0.3127f,0.6140f,0.7507f),float3(0.3028f,0.6191f,0.7618f),float3(0.2926f,0.6240f,0.7731f),float3(0.2819f,0.6285f,0.7847f),float3(0.2708f,0.6326f,0.7966f),float3(0.2592f,0.6365f,0.8088f),float3(0.2472f,0.6400f,0.8213f),float3(0.2348f,0.6431f,0.8341f),float3(0.2219f,0.6460f,0.8473f),float3(0.2085f,0.6485f,0.8610f),float3(0.1946f,0.6506f,0.8750f),float3(0.1802f,0.6524f,0.8895f),float3(0.1654f,0.6539f,0.9044f),float3(0.1500f,0.6550f,0.9198f)};

// The distance to one blade along PT: tapered, ruffled at its edges, with a vein down the middle.
static float ribbon(float3 p,float ph,thread float &so){
  float best=1e9,s0=0,lat=0;
  for(int i=0;i<84;i++){ float2 a=PT[i].xy,ab=PT[i+1].xy-a,ap=p.xy-a; float l2=dot(ab,ab); float t=dot(ap,ab)/l2;
    float tc=clamp(t,0.0,(i==83)?3.0:1.0); float2 q=ap-ab*tc; float dd=dot(q,q);
    if(dd<best){best=dd; s0=mix(PT[i].z,PT[i+1].z,tc); lat=sign(ab.x*ap.y-ab.y*ap.x)*sqrt(dd);} }
  float t=clamp(s0/0.9198,0.0,1.0); so=t;
  float prof=(0.12+0.88*smoothstep(0.03,0.46,t))*pow(max(1.0-pow(t,3.0),0.0),0.85);
  float w=0.132*prof*(1.0+0.05*sin(s0*31.0+ph*4.0))+0.007,h=0.03*(0.45+0.55*prof);
  float v=clamp(lat/w,-1.25,1.25),e=smoothstep(0.30,1.1,abs(v));
  float z=p.z-0.07*sin(s0*5.0+ph)*smoothstep(0.0,0.3,t)-0.034*e*sin(s0*24.0+ph*2.0+(v>0?0.0:2.2))*prof;
  h*=1.0-0.30*exp(-v*v*40.0)*prof;
  float k=length(float2(lat/w,z/h)),g=length(float2(lat/(w*w),z/(h*h)));
  float d=k*(k-1.0)/max(g,1e-4);
  d=max(d,max(s0-0.9198,-s0-0.02));
  return d*0.40;
}
static Hit mapS(float3 p){
  Hit r={1e5,-1};
  float3 c=p-float3(0,0,0.0); float dc=box(c,float3(0.044,0.385,0.044),0.042); r.d=dc; r.id=9;
  p/=0.955; float3 q=p; q.x-=0.03*sin(p.y*2.6+0.4); float sx=q.x>0?1.0:-1.0,sy=q.y>0?1.0:-1.0;
  q.x=abs(q.x); q.y=abs(q.y);
  if(q.x<0.03) { float far=0.10; if(far<r.d) {r.d=max(far,0.002); r.id=1;} return r; }
  float so; float d=ribbon(q,(sx>0?0.6:2.4)+(sy>0?0.0:1.7),so);
  { float so2; float d2=ribbon(float3(q.x,-q.y,q.z),(sx>0?0.6:2.4)+(sy>0?1.7:0.0),so2); d=smin(d,d2,0.055); }
  if(d<r.d){ r.d=d; r.id=1; }
  r.d*=0.955; return r;
}
static float3 nrm(float3 p){ float2 e=float2(0.0008,-0.0008);
  return normalize(e.xyy*mapS(p+e.xyy).d+e.yyx*mapS(p+e.yyx).d+e.yxy*mapS(p+e.yxy).d+e.xxx*mapS(p+e.xxx).d); }
static float3 plate(float2 p){   // the water behind, by position
  float t=clamp(0.5+p.y/1.65,0.0,1.0);
  float3 a=float3(0.002,0.020,0.034), b=float3(0.004,0.085,0.105), c=float3(0.03,0.36,0.36);
  float3 k=mix(a,b,smoothstep(0.0,0.6,t)); k=mix(k,c,smoothstep(0.45,1.05,t));
  float g=exp(-dot(p-float2(-0.25,0.95),p-float2(-0.25,0.95))*1.3); k+=float3(0.10,0.42,0.36)*g*0.7;
  float r2=p.x*p.x*2.2+pow(max(abs(p.y)-0.25,0.0),2.0)*3.0; k=k*0.45+float3(0.16,0.50,0.36)*exp(-r2*5.0)*0.9; return k;
}
static float rect(float3 d,float3 dir,float3 up,float2 half_,float soft){
  float3 r=normalize(cross(up,dir)),u=cross(dir,r); float z=dot(d,dir); if(z<=0)return 0; float2 q=abs(float2(dot(d,r),dot(d,u))/z)-half_;
  return smoothstep(soft,-soft,max(q.x,q.y)); }
static float3 env(float3 d){
  float up=d.y*0.5+0.5;
  float3 c=mix(float3(0.01,0.05,0.07),float3(0.10,0.36,0.36),up*up);
  c+=float3(1.0,0.97,0.88)*3.4*rect(d,normalize(float3(-0.35,0.95,0.42)),float3(0,0,1),float2(0.55,0.34),0.06);
  c+=float3(1.0,0.95,0.8)*2.0*rect(d,normalize(float3(0.25,0.55,-0.8)),float3(0,1,0),float2(0.8,0.5),0.3);
  c+=float3(0.7,0.95,1.0)*1.6*rect(d,normalize(float3(0.9,0.1,0.5)),float3(0,1,0),float2(0.18,0.9),0.08);
  c+=float3(1.0)*0.5*rect(d,normalize(float3(-0.5,0.2,1.0)),float3(0,1,0),float2(0.6,0.6),0.4);
  return c;
}
static float3 albp(float3 p){ float t=smoothstep(0.60,0.27,abs(p.x));
  float3 a=float3(0.12,0.93,0.60),b=float3(0.66,0.965,0.14),c=float3(0.992,0.80,0.08);
  return t<0.5?mix(a,b,t*2):mix(b,c,t*2-1); }
static float3 sph(thread uint &s){ float z=1-2*rnd(s),a=6.2831853*rnd(s),r=sqrt(max(0.0,1-z*z)); return float3(r*cos(a),r*sin(a),z); }
kernel void render(constant U &u [[buffer(0)]], device float4 *acc [[buffer(1)]], uint2 g [[thread_position_in_grid]]){
  uint s=(g.y*u.w+g.x)*9781u+u.frame*6271u+17u; pcg(s);pcg(s);
  float4 sum=0;
  for(int k=0;k<4;k++){
    float2 px=(float2(g)+float2(rnd(s),rnd(s)))/float2(u.w,u.h)*2-1; px.y=-px.y;
    float3 cam=float3(0.0,0.0,6.0), tgt=float3(px,0); float3 ro=cam, rd=normalize(tgt-cam); ro+=rd*4.6;
    float3 thr=1, L=0; bool inside=false; bool hitany=false; int cid=-1;
    for(int b=0;b<72;b++){
      float t=0; bool hit=false; Hit h; float fly=1e5;
      float sig=20.0;
      if(inside) fly=-log(max(rnd(s),1e-6))/sig;
      float maxt=inside?fly:4.0;
      for(int i=0;i<(inside?40:150);i++){ h=mapS(ro+rd*t); float d=inside?-h.d:h.d; if(d<0.0006){hit=true;break;} t+=max(d,0.0005); if(t>maxt)break; }
      if(!hit){
        if(inside && t>=fly){ ro+=rd*fly;   thr*=albp(ro); 
          float gg=0.35; float ct=(1+gg*gg-pow((1-gg*gg)/(1-gg+2*gg*rnd(s)),2))/(2*gg); float a=6.2831853*rnd(s),st=sqrt(max(0.0,1-ct*ct));
          float3 up=abs(rd.z)<0.9?float3(0,0,1):float3(1,0,0),tx=normalize(cross(up,rd)),ty=cross(rd,tx); rd=normalize(tx*st*cos(a)+ty*st*sin(a)+rd*ct);
          float mx=max(thr.x,max(thr.y,thr.z)); if(b>12){ if(rnd(s)>mx)break; thr/=mx; } continue; }
        if(inside) break;
        if(!hitany) break;
        float3 e=env(rd); 
        if(rd.z<-0.5){ float2 bp=(ro+rd*((-0.6-ro.z)/rd.z)).xy; e=mix(e,plate(bp)*1.4+e*0.25,smoothstep(0.5,0.9,-rd.z)); }
        L+=thr*min(e,float3(14.0)); break;
      }
      ro+=rd*t; hitany=true;
      if(h.id==9){ L+=thr*(b==0?float3(1.0,1.0,0.97)*1.6:float3(1.0,0.93,0.72)*30.0); break; }
      if(h.id>=0) cid=h.id;
      float3 n=nrm(ro); if(dot(n,rd)>0)n=-n;
      n=normalize(n+0.045*sph(s));
      float eta=inside?1.38:1.0/1.38; float c=clamp(-dot(rd,n),0.0,1.0); float k2=1-eta*eta*(1-c*c);
      float F=1; if(k2>0){ float ct=sqrt(k2); float n1=inside?1.38:1.0,n2=inside?1.0:1.38; float a=(n1*c-n2*ct)/(n1*c+n2*ct),bb=(n1*ct-n2*c)/(n1*ct+n2*c); F=0.5*(a*a+bb*bb); }
      if(rnd(s)<F){ rd=reflect(rd,n); ro+=n*0.002; } else { rd=refract(rd,n,eta); ro-=n*0.002; inside=!inside; }
    }
    if(!all(isfinite(L))) L=0;
    sum+=float4(min(L,float3(12.0)),hitany?1:0);
  }
  acc[g.y*u.w+g.x]+=sum/4.0;
}
