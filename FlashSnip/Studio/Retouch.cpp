#include "Retouch.h"
#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

// Local image repair. No pixels under the stroke are used as donors. A
// multiresolution Laplace solve models smooth backgrounds. Axis-aligned
// repeating textures are continued at the best matching phase. Corresponding
// edges on opposite sides of the brush restore rules, borders and dividers.
namespace {
using Color=float __attribute__((ext_vector_type(4)));
using Pixels=std::vector<Color>;
using Map=std::vector<uint8_t>;
inline float gap(Color a,Color b){
    Color d=a-b;
    return std::abs(d[0])+std::abs(d[1])+std::abs(d[2])+std::abs(d[3]);
}
void relax(Pixels &im,const Map &mask,int w,int h,int depth){
    std::vector<int> holes;
    holes.reserve(mask.size()/4+1);
    for(int i=0;i<w*h;i++){if(mask[i])holes.push_back(i);}
    if(holes.empty())return;
    if(std::max(w,h)>18 && depth<12){
        const int W=(w+1)/2,H=(h+1)/2;
        Pixels coarse(W*H,Color{});
        Map empty(W*H,0);
        for(int y=0;y<h;y+=2)for(int x=0;x<w;x+=2){
            Color sum={}; int count=0;
            for(int j=y;j<std::min(h,y+2);j++)for(int i=x;i<std::min(w,x+2);i++){
                int p=j*w+i;
                if(!mask[p]){sum+=im[p];++count;}
            }
            int d=y/2*W+x/2;
            if(count)coarse[d]=sum/float(count);else empty[d]=1;
        }
        relax(coarse,empty,W,H,depth+1);
        for(int p:holes){
            int x=p%w,y=p/w;
            int a=x/2,b=y/2,c=std::clamp(a+(x%2?1:-1),0,W-1),d=std::clamp(b+(y%2?1:-1),0,H-1);
            im[p]=coarse[b*W+a]*0.5625f+(coarse[b*W+c]+coarse[d*W+a])*0.1875f+coarse[d*W+c]*0.0625f;
        }
    }else{
        Color sum={};int count=0;
        for(int p=0;p<w*h;p++)if(!mask[p]){sum+=im[p];++count;}
        if(!count)return;
        for(int p:holes)im[p]=sum/float(count);
    }
    const int passes=std::max(w,h)<=30?64:holes.size()<20000?22:12;
    for(int step=0;step<passes;step++){
        float change=0;
        for(int k=0;k<int(holes.size());k++){
            int p=holes[step%2?k:holes.size()-1-k],x=p%w;
            int l=p-(x!=0),r=p+(x!=w-1),t=p-(p>=w?w:0),b=p+(p<w*(h-1)?w:0);
            Color adjustment=(im[l]+im[r]+im[t]+im[b])*0.25f-im[p];
            im[p]+=adjustment*1.41f;
            change=std::max(change,gap(adjustment,Color{}));
        }
        if(change<0.06f)break;
    }
}

struct Period{int step=0;float score=999;};
// Sample known points at fixed, relatively prime intervals. A period must
// explain the whole neighbourhood rather than only a flat margin.
Period period(const Pixels &im,const Map &m,int w,int h,bool vertical){
    Period best;
    const int size=vertical?h:w,stride=vertical?w:1;
    const int span=std::min(220,size/3);
    if(span<1)return best;
    const int hop=std::max(1,w*h/1703);
    for(int s=1;s<=span;s++){
        int count=0,far=0;float total=0;
        for(int p=0;p<w*h;p+=hop){
            int x=vertical?p/w:p%w;
            if(m[p] || x+s>=size)continue;
            const int q=p+s*stride;
            if(m[q])continue;
            float d=gap(im[p],im[q]);
            ++count;total+=d;
            if(d>16)++far;
        }
        if(count<32 || far*25>count)continue;
        float score=total/count;
        if(score<4 && score<best.score-0.05f){
            best={s,score};
            if(score<0.02f)break;
        }
    }
    return best;
}
struct Match{Color color={};float score=0;};
void sweep(const Pixels &im,const Map &mask,std::vector<Match>&matches,int w,int h,bool vertical,Period pattern){
    const int lines=vertical?w:h,len=vertical?h:w,stride=vertical?w:1,parallel=vertical?1:w;
    for(int line=0;line<lines;line++){
        int base=vertical?line:line*w;
        int x=0;
        while(x<len){
            if(!mask[base+x*stride]){++x;continue;}
            const int a=x-1;
            while(x<len && mask[base+x*stride])++x;
            const int b=x;
            if(a<0 && b>=len)continue;
            int left=base+a*stride,right=base+b*stride;
            float score=0;
            if(a>=0 && b<len){
                float contrast=0,mismatch=gap(im[left],im[right]);
                int count=0;
                for(int offset:{-5,-3,-1,1,3,5}){
                    if(line+offset<0 || line+offset>=lines)continue;
                    int l=left+offset*parallel,r=right+offset*parallel;
                    if(mask[l] || mask[r])continue;
                    ++count;mismatch+=gap(im[l],im[r]);
                    contrast=std::max(contrast,std::min(gap(im[l],im[left]),gap(im[r],im[right])));
                }
                // A fine line should continue across a gap only when both
                // the adjacent colour and the two cross sections agree.
                if(count && gap(im[left],im[right])<21 && mismatch/(count+1)<20 && contrast>40)
                    score=7.f+std::min(3.f,contrast/160.f)-mismatch/(count+1)*0.15f;
            }
            for(int i=a+1;i<b;i++){
                const int p=base+i*stride;
                auto &out=matches[p];
                if(score>out.score){
                    out={im[left]+(im[right]-im[left])*(float(i-a)/(b-a)),score};
                }
                if(pattern.step>0){
                    const int s=pattern.step;
                    int L=i-((i-a+s-1)/s)*s,R=i+((b-i+s-1)/s)*s;
                    int lp=base+L*stride,rp=base+R*stride;
                    const bool okL=L>=0 && !mask[lp],okR=R<len && !mask[rp];
                    if(!okL && !okR)continue;
                    const float residual=okL && okR?gap(im[lp],im[rp]):0;
                    if(residual>60 && pattern.score>0.1f)continue;
                    const float weight=pattern.score<0.1f?12.f:(okL&&okR?8.5f:4.4f)-pattern.score*0.65f;
                    if(weight<=out.score)continue;
                    Color c=okL && okR?im[lp]+(im[rp]-im[lp])*(float(i-L)/(R-L)):okL?im[lp]:im[rp];
                    out={c,weight};
                }
            }
        }
    }
}
}
int32_t pinloomRepair(uint8_t *rgba,const uint8_t *mask,int32_t width,int32_t height){
    if(!rgba || !mask || width<1 || height<1 || int64_t(width)*height>2500000)return 0;
    const int n=width*height;
    try{
        Map m(n,0);
        Pixels im(n,Color{});
        int count=0;
        for(int i=0;i<n;i++){
            if(mask[i]){m[i]=1;++count;continue;}
            auto p=&rgba[4*i];
            im[i]=Color{float(p[0]),float(p[1]),float(p[2]),float(p[3])};
        }
        if(!count || count==n)return 0;
        const auto horizontal=period(im,m,width,height,false);
        const auto vertical=period(im,m,width,height,true);
        relax(im,m,width,height,0);
        std::vector<Match> matches(n);
        sweep(im,m,matches,width,height,false,horizontal);
        sweep(im,m,matches,width,height,true,vertical);
        for(int i=0;i<n;i++)if(m[i]){
            const auto &f=matches[i];
            float portion=std::clamp((f.score-2.f)/4.f,0.f,1.f);
            Color color=im[i]+(f.color-im[i])*portion;
            int alpha=std::clamp(int(color[3]+0.5f),0,255);
            rgba[4*i+3]=uint8_t(alpha);
            for(int k=0;k<3;k++)rgba[4*i+k]=uint8_t(std::clamp(int(color[k]+0.5f),0,alpha));
        }
        return 1;
    }catch(...){return 0;}
}
