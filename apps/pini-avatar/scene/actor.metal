#include <metal_stdlib>
using namespace metal;

struct Frame { float4x4 bones[23]; float face[8]; float4 coat; float4 effects; float4 dynamics; float4 gaze; float4 prop; float4 gesture; };
struct Pixel { float4 position [[position]]; float2 uv; };
vertex Pixel avatarVertex(uint id [[vertex_id]]) {
    float2 uv=float2((id<<1)&2,id&2);
    return {float4(uv.x*2-1,1-uv.y*2,0,1),uv};
}
float oval(float2 p,float x,float y) {return (length(p/float2(x,y))-1)*min(x,y);}
void ink(thread float4 &c,float d,float3 rgb,float aa) {
    c=mix(c,float4(rgb,1.),1.-smoothstep(-aa,aa,d));
}
float box(float2 p,float2 halfSize,float radius){
    float2 d=abs(p)-halfSize+radius;
    return length(max(d,0.))+min(max(d.x,d.y),0.)-radius;
}
fragment float4 overlay(Pixel in [[stage_in]],texture2d<float> image [[texture(0)]],
                        constant float &opacity [[buffer(1)]],constant Frame &f [[buffer(0)]]) {
    constexpr sampler sample2d(filter::linear);
    float4 c=image.sample(sample2d,in.uv);
    c.a*=opacity;
    float2 xy=in.uv*float2(180,210);
    float aa=max(.38f,fwidth(xy.x)*.6f);
    float3 navy=float3(.09,.17,.38),paper=float3(.96,.98,1.),gold=float3(1.,.69,.22);
    if(f.prop.y!=0.)ink(c,box(xy-float2(f.prop.y<0.?177.:3.,105.),float2(1.6,32.),1.5),float3(.3,.5,1.),aa);
    int job=int(f.prop.x);
    if(!job)return c;
    // 小尺寸道具使用逻辑像素距离场，随工作节奏变化，避免额外贴图。
    float t=f.effects.w;
    float2 p=xy-float2(87.,137.-f.effects.y-2.*f.dynamics.z);
    if(job==3){
        ink(c,box(p,float2(24,9),3.),navy,aa);
        for(int i=0;i<2;i++)for(int j=0;j<7;j++)
            ink(c,box(p-float2(j*6-18,i*6-3),float2(2.3,2),.8),sin(t*17.+j+i)> .86?gold:paper,aa);
    }else if(job==4){
        p-=float2(15.+4.*sin(t*5.),-6.);
        ink(c,length(p-clamp(dot(p,float2(1,1))/2.,7.,18.))-3.,navy,aa);
        ink(c,length(p)-12.,navy,aa);
        ink(c,length(p)-9.,float3(.57,.9,1.),aa);
        ink(c,length(p+float2(3,4))-2.6,paper,aa);
    }else {
        ink(c,box(p,float2(15,13),3.),navy,aa);
        ink(c,box(p,float2(13,11),2.),paper,aa);
        if(job==2)ink(c,length(p+float2(3,0))-6.,float3(.98,.45,.52),aa);
        else for(int i=0;i<3;i++)ink(c,box(p-float2(-2,i*6-6),float2(8,1),1.),navy,aa);
        if(job!=5){
            float2 q=p-float2(4.+sin(t*7.)*4.,2.);
            ink(c,length(q-clamp(dot(q,float2(1,-1))/2.,0.,15.)*float2(1,-1))-3.,navy,aa);
            ink(c,length(q-clamp(dot(q,float2(1,-1))/2.,2.,14.)*float2(1,-1))-2.,gold,aa);
        }else ink(c,box(p-float2(8.+sin(t*3.)*5.,0),float2(2,11),1.),float3(.39,.65,1.),aa);
    }
    return c;
}
constant float3 ice=float3(.63,.97,1.);
fragment float4 character(Pixel in [[stage_in]],constant Frame &f [[buffer(0)]]) {
    float2 p=in.uv*float2(180,210)-float2(28,48);
    float aa=max(.35f,fwidth(p.x)*.6f);
    float4 c=float4(0.);
    float2 ground=p-float2(62,119);
    // 脚下窄阴影随起跳散开，环境阴影留在地面。
    float contact=saturate(1.-f.effects.y/18.);
    float2 base=(ground+float2(4.,0.))/float2(26.,4.);
    float2 foot=float2((abs(ground.x+4.)-10.)/8.,ground.y/2.);
    c=float4(.04,.09,.24,.14*exp(-dot(base,base))+.26*contact*exp(-dot(foot,foot)));
    // 粒子随落地时刻产生，按速度和重力散开，不需要纹理或粒子常驻对象。
    float k=f.effects.x;
    if(k>=0. && k<1.) {
        for(int i=0;i<10;i++){
            float n=float(i/2);
            float2 spark=ground-float2((i%2==0?1.:-1.)*(16.+k*(32.+10.*n)),k*(78.*k-54.-n*16.));
            float size=(1.-k)*3.6;
            float d=min(oval(spark,size*1.5,size*.45),oval(spark,size*.45,size*1.5));
            ink(c,d,i%3==0?ice:float3(1.,.76,.19),aa);
        }
    }
    if (f.effects.z>0.) {
        float d=abs(length(ground*float2(1.,3.))-(34.+f.effects.z*8.));
        ink(c,d-1.5,ice,aa);
    }
    return c;
}
// 网格布局与构建期 pack_model.py 一致，静态网格只上传一次。
struct Vertex {
    packed_float3 point, normal;
    uchar4 joints;
    half weights[4];
    uint material;
    int offset;
    uint feature;
};
static_assert(sizeof(Vertex)==48, "vertex stride");
struct Sample {
    float4 position [[position]];
    float3 normal;
    uint material [[flat]];
};
vertex Sample skin(uint id [[vertex_id]],device const Vertex *vertices [[buffer(0)]],
                   device const packed_float3 *morphs [[buffer(1)]],
                   constant Frame &f [[buffer(2)]]) {
    Vertex v=vertices[id];
    float3 p=v.point;
    if(v.offset>=0)
        for(int i=0;i<8;i++){
            float weight=v.feature==1?mix(f.face[i],i==1?1.f:0.f,f.dynamics.w):f.face[i];
            p+=float3(morphs[v.offset+i])*weight;
        }
    // 在蒙皮前沿弧面平移，眼睛先行，头部跟上后收回部分偏移。
    if(v.feature!=0) {
        float2 shift=f.gaze.xy*float2(.103,.056)*(1.-.32*f.gaze.z);
        if(v.feature==2) shift.y+=.038*max(0.,sign(p.x)*f.gaze.x);
        float2 relative=p.xy-float2(0.,2.08);
        p.z-=dot(shift*(2.*relative+shift),float2(.29,.48));
        p.xy+=shift;
    }
    float4x4 m=f.bones[v.joints.x]*float(v.weights[0]);
    for(int i=1;i<4;i++)m+=f.bones[v.joints[i]]*float(v.weights[i]);
    // 连点时面颊轻微鼓起。
    p.x*=1.+.09*f.gesture.w*exp(-powr(abs(p.y-1.89)*5.,2.));
    p=(m*float4(p,1)).xyz;
    float3 n=(m*float4(float3(v.normal),0)).xyz;
    float a=-f.dynamics.x;
    float2x2 turn=float2x2(cos(a),sin(a),-sin(a),cos(a));
    p.y*=1.+f.dynamics.y*.32+f.dynamics.z*.008;
    p.xy=turn*(p.xy-float2(0,1.8))+float2(-.12,1.8);
    n.xy=turn*n.xy;
    float y=167.-p.y*39.-f.effects.y;
    return {float4(p.x*39./90.,1.-y/105.,.5-p.z*.16,1.),n,v.material};
}
fragment float4 paint(Sample v [[stage_in]],constant Frame &f [[buffer(0)]]) {
    float3 n=normalize(v.normal);
    float3 key=normalize(float3(-.48,.84,.65));
    float diffuse=.69+.35*smoothstep(-.85,.95,dot(n,key));
    float rim=pow(saturate(1.-abs(n.z)),3.);
    float sheen=pow(saturate(dot(n,normalize(float3(-.46,.6,1.)))),9.);
    float3 color=f.coat.rgb;
    switch(v.material) {
        case 0:color=float3(.57,.74,1.);break;
        case 1:color=float3(1.,.98,1.);break;
        case 2:return float4(.97,.36,.45,1.);
        case 3:{
            // 将柔光限制在面罩上缘，眉眼保持清晰。
            float2 glint=(n.xy-float2(-.38,.62))/float2(.27,.095);
            float3 glass=mix(float3(.045,.069,.175),float3(.115,.20,.39),smoothstep(-.5,.88,n.y));
            return float4(glass+.19*exp(-dot(glint,glint))+.08*rim,1.);
        }
        case 4:return float4(1.,.985,.91,1.);
        case 6:return float4(1.,.51,.47,1.);
        case 7:color=float3(.14,.21,.53);break;
    }
    return float4(color*diffuse+float3(.12,.16,.21)*rim+sheen*.105,1.);
}
