/* FlashSnip, GPL-3.0. Encode long captures one band at a time. */
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <setjmp.h>
#include "../../Vendor/Page/LPPage.h"
#include "../../Vendor/Page/png.h"
#include "../../Vendor/Page/jpeglib.h"

typedef struct {
    struct jpeg_error_mgr errors;
    jmp_buf recovery;
    struct jpeg_compress_struct compressor;
    int initialized;
    png_structp png;
    png_infop info;
} PageCodec;

static void jpegFailure(j_common_ptr c) {
    PageCodec *codec=(PageCodec *)c->err;
    longjmp(codec->recovery,1);
}

int LPWritePage(int source,const char *destination,int width,int start,int end,int transpose,
                int reverse,int jpeg,int quality,LPContinue proceed,void *context) {
    const int count=end-start, w=transpose ? count:width, h=transpose ? width:count;
    int limit=jpeg ? 65000:2000000;
    struct stat attr;
    if(width<1 || width>100000 || start<0 || end<=start || w>limit || h>limit ||
       fstat(source,&attr)!=0 || attr.st_size<(int64_t)width*end*4) return 1;
    size_t length=(size_t)width*end*4;
    uint8_t *memory=mmap(0,length,PROT_READ,MAP_PRIVATE,source,0);
    if(memory==MAP_FAILED) return 2;
    FILE *out=fopen(destination,"wbx");
    if(!out){munmap(memory,length);return 3;}
    PageCodec *codec=calloc(1,sizeof(PageCodec));
    int band=transpose ? (int)((32*1024*1024)/((size_t)w*3)):1;
    if(band>256)band=256;
    if(band<1)band=1;
    uint8_t *rows=malloc((size_t)band*w*3);
    volatile int status=4;
    if(!codec || !rows) goto finish;
    if(jpeg){
        codec->compressor.err=jpeg_std_error(&codec->errors);
        codec->errors.error_exit=jpegFailure;
        if(setjmp(codec->recovery)) goto finish;
        jpeg_create_compress(&codec->compressor);
        codec->initialized=1;
        jpeg_stdio_dest(&codec->compressor,out);
        codec->compressor.image_width=w;codec->compressor.image_height=h;
        codec->compressor.input_components=3;codec->compressor.in_color_space=JCS_RGB;
        jpeg_set_defaults(&codec->compressor);
        jpeg_set_quality(&codec->compressor,quality,TRUE);
        jpeg_start_compress(&codec->compressor,TRUE);
    } else {
        codec->png=png_create_write_struct(PNG_LIBPNG_VER_STRING,0,0,0);
        if(!codec->png) goto finish;
        if(setjmp(png_jmpbuf(codec->png))) goto finish;
        codec->info=png_create_info_struct(codec->png);
        if(!codec->info) goto finish;
        png_init_io(codec->png,out);
        png_set_user_limits(codec->png,2000000,2000000);
        png_set_IHDR(codec->png,codec->info,w,h,8,PNG_COLOR_TYPE_RGB,PNG_INTERLACE_NONE,
                     PNG_COMPRESSION_TYPE_BASE,PNG_FILTER_TYPE_BASE);
        png_set_sRGB(codec->png,codec->info,PNG_sRGB_INTENT_PERCEPTUAL);
        png_set_compression_level(codec->png,4);
        png_set_filter(codec->png,PNG_FILTER_TYPE_BASE,PNG_FILTER_SUB|PNG_FILTER_UP);
        png_write_info(codec->png,codec->info);
    }
    int interval=h/500>1 ? h/500:1;
    for(int y=0;y<h;y+=band){
        int n=y+band<=h ? band:h-y;
        if((transpose || y%interval==0) && proceed && !proceed(context,(double)y/h)){status=5;goto finish;}
        if(transpose){
            for(int x=0;x<w;x++){
                const uint8_t *input=memory+((size_t)(reverse ? end-1-x:start+x)*width+y)*4;
                for(int j=0;j<n;j++,input+=4){
                    uint8_t *out_pixel=rows+((size_t)j*w+x)*3;
                    out_pixel[0]=input[2];out_pixel[1]=input[1];out_pixel[2]=input[0];
                }
            }
        } else {
            const uint8_t *input=memory+(size_t)(reverse ? end-1-y:start+y)*width*4;
            for(int x=0;x<w;x++,input+=4){rows[3*x]=input[2];rows[3*x+1]=input[1];rows[3*x+2]=input[0];}
        }
        for(int j=0;j<n;j++){
            uint8_t *row=rows+(size_t)j*w*3;
            if(jpeg){if(jpeg_write_scanlines(&codec->compressor,&row,1)!=1)goto finish;}
            else png_write_row(codec->png,row);
        }
    }
    if(jpeg)jpeg_finish_compress(&codec->compressor);
    else png_write_end(codec->png,codec->info);
    status=0;
finish:
    if(codec && codec->initialized)jpeg_destroy_compress(&codec->compressor);
    if(codec && codec->png)png_destroy_write_struct(&codec->png,&codec->info);
    free(codec);free(rows);
    if(fclose(out)!=0)status=3;
    munmap(memory,length);
    if(status!=0)unlink(destination);
    return status;
}
