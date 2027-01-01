// FlashSnip, GPL-3.0. Image processing / model protocol adapted from
// RapidLaTeXOCR (MIT, © 2023 RapidAI) and LaTeX-OCR (MIT, © 2021 Lukas Blecher).
// An isolated, network-free math reader. Reads a PNG on stdin, returns TeX.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <Accelerate/Accelerate.h>
#include <onnxruntime_cxx_api.h>
#include <numeric>
#include <algorithm>
#include <iostream>
#include <memory>
#include <vector>
using namespace std;

struct Gray {
    int w,h;
    vector<uint8_t> px;
    Gray(int width, int height):w(width),h(height),px(size_t(w)*h,255){}
    static Gray input(NSData *data) {
        auto src = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
        if (!src) throw runtime_error("Invalid image");
        NSDictionary *opts = @{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                               (id)kCGImageSourceCreateThumbnailWithTransform:@YES,
                               (id)kCGImageSourceThumbnailMaxPixelSize:@4096};
        auto cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
        CFRelease(src);
        if (!cg) throw runtime_error("Cannot decode image");
        Gray g((int)CGImageGetWidth(cg),(int)CGImageGetHeight(cg));
        auto cs = CGColorSpaceCreateDeviceGray();
        auto ctx = CGBitmapContextCreate(g.px.data(),g.w,g.h,8,g.w,cs,kCGImageAlphaNone);
        CGColorSpaceRelease(cs);
        if(!ctx){CGImageRelease(cg);throw runtime_error("Cannot create image");}
        CGContextDrawImage(ctx,CGRectMake(0,0,g.w,g.h),cg);
        CGContextRelease(ctx); CGImageRelease(cg);
        return g;
    }
    Gray rescale(int W,int H) const {
        W=max(1,W); H=max(1,H);
        double r=max({1.,W/672.,H/192.});
        Gray g(max(1,int(W/r)),max(1,int(H/r)));
        vImage_Buffer a{(void*)px.data(),size_t(h),size_t(w),size_t(w)};
        vImage_Buffer b{g.px.data(),size_t(g.h),size_t(g.w),size_t(g.w)};
        if(vImageScale_Planar8(&a,&b,nullptr,kvImageHighQualityResampling)!=kvImageNoError)
            throw runtime_error("Resize failed");
        return g;
    }
    Gray normalized() const {
        auto [minv,maxv]=minmax_element(px.begin(),px.end());
        if(*maxv-*minv < 5) throw runtime_error("No visible ink");
        int lo=*minv, range=*maxv-lo;
        bool invert=(accumulate(px.begin(),px.end(),0.0)/px.size()-lo)*2 < range;
        Gray g(w,h); int l=w,r=-1,t=h,b=-1;
        for(int y=0;y<h;y++) for(int x=0;x<w;x++) {
            int value=(int(px[y*w+x])-lo)*255/range;
            if(invert)value=255-value;
            g.px[y*w+x]=value;
            if(value<128){l=min(l,x);r=max(r,x);t=min(t,y);b=max(b,y);}
        }
        if(r<=l || b<=t) throw runtime_error("No formula");
        Gray padded(((r-l+32)/32)*32,((b-t+32)/32)*32);
        for(int i=t;i<=b;i++)
            copy_n(g.px.data()+i*w+l, r-l+1, padded.px.data()+(i-t)*padded.w);
        return padded;
    }
};

struct Graph {
    Ort::Session sess;
    Ort::AllocatorWithDefaultOptions allocator;
    vector<Ort::AllocatedStringPtr> names;
    vector<const char*> inputs;
    Ort::AllocatedStringPtr output;
    Graph(Ort::Env&env,const Ort::SessionOptions&o, const string& path):
      sess(env,path.c_str(),o),output(sess.GetOutputNameAllocated(0,allocator)){
        for(size_t i=0;i<sess.GetInputCount();++i) {
            names.push_back(sess.GetInputNameAllocated(i,allocator));inputs.push_back(names.back().get());
        }
    }
    Ort::Value run(const Ort::Value *arr, size_t n) {
        const char* label=output.get();
        if(n!=inputs.size()) throw runtime_error("Unexpected model interface");
        auto res=sess.Run(Ort::RunOptions{nullptr},inputs.data(),arr,n,&label,1);
        return std::move(res[0]);
    }
};
static int largest(const Ort::Value& v){
    auto info=v.GetTensorTypeAndShapeInfo();
    auto sz=info.GetElementCount();auto shape=info.GetShape();
    if (shape.empty() || shape.back()<=0 || sz<size_t(shape.back()))throw runtime_error("No prediction");
    const float *end=v.GetTensorData<float>()+sz;
    const float *first=end-shape.back();
    return int(max_element(first,end)-first);
}

static NSString *recognize(const Gray& image, NSString *resources){
    string path=string(resources.fileSystemRepresentation)+"/";
    NSDictionary *tokenizer=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:[resources stringByAppendingPathComponent:@"tokenizer.json"]] options:0 error:nil];
    NSDictionary *vocab=tokenizer[@"model"][@"vocab"];
    NSMutableDictionary *tokens=[NSMutableDictionary dictionary];
    for(NSString *k in vocab)tokens[vocab[k]]=k;
    if(tokens.count<100)throw runtime_error("Tokenizer missing");
    Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "FlashSnipFormula");
    Ort::SessionOptions opts;opts.SetIntraOpNumThreads(3); opts.SetInterOpNumThreads(1);
    opts.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    auto cpu=Ort::MemoryInfo::CreateCpu(OrtArenaAllocator,OrtMemTypeDefault);
    Gray src=image.normalized();
    if (src.w>672 || src.h>192)src=src.rescale(src.w,src.h);
    int w=src.w,h=src.h;
    vector<float> pixels;
    auto input=Ort::Value(nullptr);
    {
        Graph resize(env,opts,path+"image_resizer.onnx");
        for(int i=0;i<8;i++){
            Gray g=src.rescale(w,h).normalized();
            int64_t shape[]={1,1,g.h,g.w};
            pixels.resize(g.px.size());
            transform(g.px.begin(),g.px.end(),pixels.begin(),[](uint8_t n){return (n/255.f-.7931f)/.1738f;});
            input=Ort::Value::CreateTensor<float>(cpu,pixels.data(),pixels.size(),shape,4);
            int width=clamp((largest(resize.run(&input,1))+1)*32,32,672);
            if(width==g.w || (w==width && i>0))break;
            h=clamp(h*width/g.w,1,768); w=width;
        }
    }
    Ort::Value context(nullptr);
    {
        Graph enc(env,opts,path+"encoder.onnx");
        context=enc.run(&input,1);
    }
    Graph dec(env,opts,path+"decoder.onnx");
    int64_t ids[513]={1}; bool mask[513];fill_n(mask,513,true);
    NSMutableString *latex=[NSMutableString string];
    for(int i=1;i<=512;i++){
        int64_t shape[]={1,i};
        Ort::Value inputs[]={Ort::Value::CreateTensor<int64_t>(cpu,ids,i,shape,2),
            Ort::Value::CreateTensor<bool>(cpu,mask,i,shape,2),std::move(context)};
        int index=largest(dec.run(inputs,3));context=std::move(inputs[2]);
        if (index<=2)break;
        ids[i]=index;
        NSString *part=tokens[@(index)];
        if(!part)break;
        [latex appendString:part];
        if(i>20 && equal(ids+i-7,ids+i+1,ids+i-15) && equal(ids+i-7,ids+i+1,ids+i-11))break;
    }
    for(NSString *sym in @[@"Ġ",@"Ċ",@"č"])[latex replaceOccurrencesOfString:sym withString:@" " options:0 range:NSMakeRange(0,latex.length)];
    // Whitespace normalization is selected by the GUI after decoding.
    return [latex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if(argc!=2)return 2;
        try {
            NSData *data=[[NSFileHandle fileHandleWithStandardInput] readDataToEndOfFile];
            NSString *text=recognize(Gray::input(data), [NSString stringWithUTF8String:argv[1]]);
            if(!text.length)return 4;
            printf("%s\n",text.UTF8String);return 0;
        } catch (const std::exception& err) {
            fprintf(stderr,"%s\n",err.what());return 3;
        }
    }
}
