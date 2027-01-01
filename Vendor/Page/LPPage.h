#pragma once
typedef int (*LPContinue)(void *,double);
// The input is a private, seekable BGRA spool. start and end are normalized, pre-flip row offsets.
int LPWritePage(int source,const char *destination,int width,int start,int end,int transpose,
                int reverse,int jpeg,int quality,LPContinue proceed,void *context);
