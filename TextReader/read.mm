// FlashSnip, GPL-3.0. Standalone inference for the PP-OCR detector and CTC
// recognizer distributed by RapidOCR (Apache 2.0). See NOTICE.md.
// Reads one picture from stdin. Emits text and normalized geometry, no files.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

namespace {
using std::vector;
using std::string;
using std::min;
using std::max;
using std::runtime_error;

struct Point {
    float x=0,y=0;
    Point operator+(Point q) const {return {x+q.x,y+q.y};}
    Point operator-(Point q) const {return {x-q.x,y-q.y};}
    Point operator*(float scale) const {return {x*scale,y*scale};}
    float dot(Point q) const {return x*q.x+y*q.y;}
    Point normal() const {return {-y,x};}
    float length() const {return hypotf(x,y);}
};

struct Photo {
    int w=0,h=0;
    NSData *bytes=nil;
    const uint8_t *pixels=nullptr;
    // For the application the input is tightly packed premultiplied RGBA8.
    // A PNG/JPEG input is also supported for offline fixtures and diagnostics.
    Photo(NSData *data,int W,int H){
        if(W||H){
            if(W<1||H<1||W>32000||H>32000||size_t(W)*H>32*1024*1024 ||
               data.length!=size_t(W)*H*4) throw runtime_error("Invalid RGBA input");
            w=W;h=H;bytes=data;
        }else{
            auto src=CGImageSourceCreateWithData((__bridge CFDataRef)data,nullptr);
            if(!src) throw runtime_error("Invalid image");
            NSDictionary *opts=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                 (id)kCGImageSourceCreateThumbnailWithTransform:@YES,
                                 (id)kCGImageSourceThumbnailMaxPixelSize:@4096};
            auto img=CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)opts);
            CFRelease(src);
            if(!img) throw runtime_error("Cannot decode");
            w=int(CGImageGetWidth(img));h=int(CGImageGetHeight(img));
            NSMutableData *rgba=[NSMutableData dataWithLength:size_t(w)*h*4];
            auto space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            auto ctx=CGBitmapContextCreate(rgba.mutableBytes,w,h,8,w*4,space,
                         kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
            CGColorSpaceRelease(space);
            if(ctx) {
                CGContextDrawImage(ctx,CGRectMake(0,0,w,h),img);
                CGContextRelease(ctx);
            }
            CGImageRelease(img);
            if(!ctx) throw runtime_error("Cannot rasterize");
            bytes=rgba;
        }
        pixels=static_cast<const uint8_t *>(bytes.bytes);
    }

    // RGB-to-BGR, bilinear resampling and normalization as one pass.
    void sample(float *dst,int stride,Point p) const {
        float u=std::clamp(p.x-0.5f,0.0f,float(w-1)),v=std::clamp(p.y-0.5f,0.0f,float(h-1));
        int x=int(u),y=int(v);
        float fx=u-x,fy=v-y;
        const auto *a=pixels+4*(w*y+x),*b=a+(x+1<w?4:0);
        const auto *c=a+(y+1<h?w*4:0),*d=c+(b-a);
        for(int i=0;i<3;++i) {
            int k=2-i;
            float top=(1-fx)*(a[k]+255-a[3])+fx*(b[k]+255-b[3]);
            float bot=(1-fx)*(c[k]+255-c[3])+fx*(d[k]+255-d[3]);
            dst[i*stride]=((1-fy)*top+fy*bot)/127.5f-1;
        }
    }
};

struct Net {
    Ort::Session model;
    Ort::AllocatorWithDefaultOptions mem;
    Ort::AllocatedStringPtr input,output;
    explicit Net(Ort::Env& env,Ort::SessionOptions& opt,const string& path):
       model(env,path.c_str(),opt),input(model.GetInputNameAllocated(0,mem)),
       output(model.GetOutputNameAllocated(0,mem)){}
    Ort::Value predict(vector<float>& v,int n,int w,int h) {
        const int64_t shape[]={n,3,h,w};
        auto cpu=Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,OrtMemTypeDefault);
        auto t=Ort::Value::CreateTensor<float>(cpu,v.data(),v.size(),shape,4);
        const char *i=input.get(),*o=output.get();
        auto r=model.Run(Ort::RunOptions{nullptr},&i,&t,1,&o,1);
        return std::move(r.front());
    }
};

struct Region {
    Point start,right,down;
    float x,y,w,h;
    string text;
    vector<float> anchors;
    float confidence=0;
    int columns=0;
    Region(Point s,Point u,Point v):start(s),right(u),down(v){
        x=s.x+min(0.f,u.x)+min(0.f,v.x);
        y=s.y+min(0.f,u.y)+min(0.f,v.y);
        w=fabsf(u.x)+fabsf(v.x);
        h=fabsf(u.y)+fabsf(v.y);
        columns=std::clamp(int(ceilf(48*u.length()/max(1.f,v.length()))),8,1920);
    }
    void rasterize(const Photo& img,float *dest,int stride) const {
        for(int y=0;y<48;++y){
            Point line=start+down*((y+0.5f)/48);
            for(int x=0;x<columns;++x)
                img.sample(dest+y*stride+x,48*stride,line+right*((x+0.5f)/columns));
        }
    }
};

// Minimum-area oriented box of the convex hull. The detector predicts a
// shrunken text polygon; expand along its own axes before resampling the row.
vector<Point> hull(vector<Point>& points) {
    std::sort(points.begin(),points.end(),[](Point a,Point b){return a.x==b.x?a.y<b.y:a.x<b.x;});
    vector<Point> out;
    for(int walk=0;walk<2;walk++){
        auto base=out.size();
        for(auto v:points){
            while(out.size()>=base+2){
                auto a=out[out.size()-2],b=out.back();
                if ((b-a).normal().dot(v-b)>0)break;
                out.pop_back();
            }
            out.push_back(v);
        }
        if(out.size()>base)out.pop_back();
        std::reverse(points.begin(),points.end());
    }
    return out;
}

void addBox(vector<Region>& boxes,vector<Point>& pts) {
    auto edge=hull(pts);
    if(edge.size()<3) return;
    float best=INFINITY,x=0,y=0,w=0,h=0;
    Point axis{1,0};
    for(size_t i=0;i<=edge.size();++i){
        Point v=i==edge.size()?Point{1,0}:edge[(i+1)%edge.size()]-edge[i];
        if(v.length()<0.01f) continue;
        v=v*(1/v.length());
        if(fabsf(v.x)<fabsf(v.y))v=v.normal();
        if(v.x<0)v=v*(-1);
        float a=INFINITY,b=INFINITY,c=-INFINITY,d=-INFINITY;
        for(auto p:edge){
            float t=p.dot(v),s=p.dot(v.normal());
            a=min(a,t);b=min(b,s);c=max(c,t);d=max(d,s);
        }
        const float area=(c-a)*(d-b);
        // Preserve horizontal baselines on nearly axis-aligned labels.
        if(area<best || (i==edge.size() && area<best*1.045f)){
            x=a;y=b;w=c-a;h=d-b;best=area;axis=v;
        }
    }
    if(min(w,h)<1.1f||w*h<9||!std::isfinite(best))return;
    float grow=max(1.35f,1.57f*(w+1)*(h+1)/(2*(w+h+2)));
    Point u=axis*(w+2*grow),v=axis.normal()*(h+2*grow);
    Point base=axis*(x-grow)+axis.normal()*(y-grow);
    if(h>w*1.9f) boxes.emplace_back(base+u,v,u*(-1));
    else boxes.emplace_back(base,u,v);
}

vector<Region> detect(Net& net,const Photo& photo) {
    int w=photo.w,h=photo.h;
    int border=std::clamp(min(w,h)/10,10,24);
    w+=2*border;h+=2*border;
    float scale=min(1664.f/max(w,h),std::clamp(736.f/min(w,h),1.f,2.f));
    const int W=max(32,int(round(w*scale/32))*32),H=max(32,int(round(h*scale/32))*32);
    vector<float> pixels(size_t(3)*W*H);
    for(int y=0;y<H;y++)for(int x=0;x<W;x++){
        Point xy{(x+.5f)*w/W-border,(y+.5f)*h/H-border};
        photo.sample(pixels.data()+y*W+x,W*H,xy);
    }
    auto result=net.predict(pixels,1,W,H);
    const auto shape=result.GetTensorTypeAndShapeInfo().GetShape();
    if(shape.size()!=4||shape[0]!=1||shape[1]!=1||shape[2]!=H||shape[3]!=W)
        throw runtime_error("Unexpected detector output");
    auto score=result.GetTensorData<float>();
    int stride=W+2;
    vector<uint8_t> map(stride*(H+2),0);
    // Dilation closes gaps where the probability dips between characters.
    for(int y=0;y<H-1;y++)for(int x=0;x<W-1;x++){
        if(score[y*W+x]>.3f){
            int p=(y+1)*stride+x+1;
            map[p]=map[p+1]=map[p+stride]=map[p+1+stride]=1;
        }
    }
    int around[]={-stride-1,-stride,-stride+1,-1,1,stride-1,stride,stride+1};
    vector<Region> boxes;
    vector<int> todo;
    vector<Point> points;
    for(int i=stride;i<(H+1)*stride && boxes.size()<640;++i) if(map[i]){
        todo.clear();points.clear();
        todo.push_back(i);map[i]=0;
        float sum=0;int count=0;
        for(size_t j=0;j<todo.size();j++){
            int p=todo[j],x=p%stride-1,y=p/stride-1;
            float prob=score[y*W+x];
            if(prob>.3f){
                sum+=prob;++count;
                points.push_back({(x+.5f)*w/W-border,(y+.5f)*h/H-border});
            }
            for(int t:around)if(map[p+t]){map[p+t]=0;todo.push_back(p+t);}
        }
        if(count>=7 && sum>count*.505f) addBox(boxes,points);
    }
    return boxes;
}

vector<string> alphabet(Net& net){
    auto meta=net.model.GetModelMetadata();
    auto words=meta.LookupCustomMetadataMapAllocated("character",net.mem);
    if(!words)throw runtime_error("Missing alphabet");
    string table=words.get();
    vector<string> labels{""}; // CTC blank
    for(size_t i=0;i<table.size();){
        const auto next=table.find('\n',i);
        labels.push_back(table.substr(i,next-i));
        if(next==string::npos) break;
        i=next+1;
    }
    labels.push_back(" ");
    return labels;
}

void readText(Net& net,vector<Region>& boxes,const Photo& img) {
    const auto labels=alphabet(net);
    // Batch similarly sized lines together. Bound the total number of frame
    // logits (18,710 classes per frame for PP-OCRv6) regardless of image size.
    std::sort(boxes.begin(),boxes.end(),[](auto& l,auto& r){return l.columns<r.columns;});
    for(size_t start=0;start<boxes.size();){
        int width=0,n=0;
        while(n<6 && start+n<boxes.size()){
            int next=max(320,(boxes[start+n].columns+31)/32*32);
            if((n+1)*next>1920) break;
            width=next;n++;
        }
        if(n<1)throw runtime_error("Invalid recognition batch");
        vector<float> batch(n*3*48*width);
        for(int j=0;j<n;++j)boxes[start+j].rasterize(img,batch.data()+j*3*48*width,width);
        auto logits=net.predict(batch,n,width,48);
        const auto shape=logits.GetTensorTypeAndShapeInfo().GetShape();
        if(shape.size()!=3||shape[0]!=n||shape[2]!=labels.size()||shape[1]<=0||shape[1]>width)
            throw runtime_error("Unexpected recognizer output");
        auto p=logits.GetTensorData<float>();
        for(int j=0;j<n;++j){
            auto &box=boxes[start+j];
            int prev=0,total=0;
            float confidence=0;
            for(int t=0;t<shape[1];t++,p+=labels.size()){
                int idx=int(std::max_element(p,p+labels.size())-p);
                if(idx!=prev && idx!=0){
                    box.text+=labels[idx];confidence+=p[idx];total++;
                    box.anchors.push_back(std::clamp((t+.5f)*width/(shape[1]*box.columns),0.f,1.f));
                }
                prev=idx;
            }
            if(total)box.confidence=confidence/total;
        }
        start+=n;
    }
}

NSData *output(vector<Region>& boxes,const Photo& img){
    std::sort(boxes.begin(),boxes.end(),[](auto& l,auto& r){return l.y+.5f*l.h<r.y+.5f*r.h;});
    // Bucket rows before sorting columns. A comparator with a fuzzy y tie is
    // not transitive and can invalidate std::sort on tightly set paragraphs.
    for(size_t i=0;i<boxes.size();){
        const auto& b=boxes[i];
        size_t j=i+1;
        for(;j<boxes.size();j++){
            auto& r=boxes[j];
            if(fabsf(b.y+.5f*b.h-r.y-.5f*r.h)>.46f*min(b.h,r.h))break;
        }
        std::sort(boxes.begin()+i,boxes.begin()+j,[](auto& l,auto& r){return l.x<r.x;});
        i=j;
    }
    auto result=[NSMutableArray array];
    for(auto& b:boxes){
        if(!(b.confidence>=.52f)||b.text.empty())continue;
        NSString *text=[NSString stringWithUTF8String:b.text.c_str()];
        if(!text.length)continue;
        auto positions=[NSMutableArray arrayWithCapacity:b.anchors.size()];
        for(auto x:b.anchors)[positions addObject:@(x)];
        float left=max(0.f,b.x/img.w),right=min(1.f,(b.x+b.w)/img.w);
        float top=min(1.f,1-b.y/img.h),bottom=max(0.f,1-(b.y+b.h)/img.h);
        if(right-left<.00001f || top-bottom<.00001f)continue;
        [result addObject:@{@"text":text,@"confidence":@(b.confidence),@"anchors":positions,
              @"vertical":@(b.h>1.9f*b.w),@"x":@(left),@"y":@(bottom),@"width":@(right-left),@"height":@(top-bottom)}];
    }
    return [NSJSONSerialization dataWithJSONObject:result options:0 error:nil];
}

NSData *recognize(const Photo& img,const string& dir,const string& detector,const string& recognizer) {
    Ort::Env env(ORT_LOGGING_LEVEL_ERROR,"FlashSnipReader");
    Ort::SessionOptions opts;
    opts.SetIntraOpNumThreads(3);opts.SetInterOpNumThreads(1);
    opts.DisableCpuMemArena();
    vector<Region> boxes;
    {
        Net net(env,opts,dir+"/"+detector);
        boxes=detect(net,img);
    }
    if(!boxes.empty()){
        Net net(env,opts,dir+"/"+recognizer);
        readText(net,boxes,img);
    }
    return output(boxes,img);
}
} // namespace

int main(int argc,char **argv){
    @autoreleasepool{
        if(argc!=2 && argc!=4) return 2;
        try {
            NSData *data=[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
            if(!data.length||data.length>128*1024*1024)return 3;
            Photo photo(data,argc==4?std::stoi(argv[2]):0,argc==4?std::stoi(argv[3]):0);
            NSData *result=recognize(photo,argv[1],"PP-OCRv6_det_small.onnx","PP-OCRv6_rec_small.onnx");
            if(!result)return 4;
            [[NSFileHandle fileHandleWithStandardOutput] writeData:result];
            return 0;
        }catch(const std::exception& e){
            fprintf(stderr,"FlashSnipReader: %s\n",e.what());return 5;
        }
    }
}
