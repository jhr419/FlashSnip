// FlashSnip • GPL-3.0. Dedicated JavaScriptCore worker, no ObjC objects exposed to scripts.
#import <Foundation/Foundation.h>
#import <JavaScriptCore/JavaScriptCore.h>
#import <sys/resource.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <errno.h>

static BOOL transfer(int fd, void *bytes, size_t length, BOOL send) {
    size_t done=0;
    while (done<length){
        ssize_t n=send ? write(fd,(char *)bytes+done,length-done) : read(fd,(char *)bytes+done,length-done);
        if(n<0 && errno==EINTR)continue;
        if(n<=0)return NO;
        done+=(size_t)n;
    }
    return YES;
}
static NSString *getPacket(void){
    uint32_t n;
    if(!transfer(STDIN_FILENO,&n,4,NO))return nil;
    n=ntohl(n);
    if(n==0 || n>1024*1024)return nil;
    NSMutableData *data=[NSMutableData dataWithLength:n];
    if(!transfer(STDIN_FILENO,data.mutableBytes,n,NO))return nil;
    return [[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
}
static BOOL sendPacket(NSString *value){
    NSData *data=[value dataUsingEncoding:NSUTF8StringEncoding];
    if(!data || data.length>1024*1024)return NO;
    uint32_t n=htonl((uint32_t)data.length);
    return transfer(STDOUT_FILENO,&n,4,YES) && transfer(STDOUT_FILENO,(void *)data.bytes,data.length,YES);
}
static void finish(NSString *text,BOOL ok){
    NSData *reply=[NSJSONSerialization dataWithJSONObject:@{@"finished":@YES,@"ok":@(ok),@"message":text ?: @""} options:0 error:nil];
    sendPacket([[NSString alloc]initWithData:reply encoding:NSUTF8StringEncoding]);
}
int main(int argc,const char **argv){
    @autoreleasepool{
        struct rlimit cpu={8,9};
        setrlimit(RLIMIT_CPU,&cpu);
        if(argc!=2)return 2;
        NSString *api=[NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[1]] encoding:NSUTF8StringEncoding error:nil];
        NSString *code=getPacket();
        if(!api || !code){finish(@"无法读取脚本。",NO);return 1;}
        JSContext *context=[JSContext new];
        __block NSString *error=nil;
        context.exceptionHandler=^(JSContext *ctx,JSValue *exception){
            NSString *line=[exception[@"line"] toString];
            error=[NSString stringWithFormat:@"第 %@ 行  %@",line ?: @"?",[exception toString]];
        };
        context[@"__bridgeToHost"]=^NSString *(NSString *request){
            @autoreleasepool{
                if(!sendPacket(request))return @"{\"error\":\"请求过长。\"}";
                return getPacket() ?: @"{\"error\":\"任务已停止。\"}";
            }
        };
        [context evaluateScript:api withSourceURL:[NSURL URLWithString:@"pinloom:api"]];
        if(!error)[context evaluateScript:code withSourceURL:[NSURL URLWithString:@"pinloom:action"]];
        finish(error ?: @"完成",error==nil);
        return error ? 1:0;
    }
}
