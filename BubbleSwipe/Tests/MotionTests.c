#include "BSMotion.h"
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
#define CHECK(x) do {checks++;if(!(x)){fprintf(stderr,"FAIL line %d: %s\n",__LINE__,#x);exit(1);}}while(0)
int main(void) {
    CHECK(BSSDragDistance(0)==0);CHECK(BSSDragDistance(-1)==0);
    CHECK(BSSDragDistance(36)==36);CHECK(BSSDragDistance(72)==72);
    CHECK(BSSDragDistance(73)>72 && BSSDragDistance(73)<73);
    CHECK(BSSDragDistance(10000)<=108);CHECK(BSSDragDistance(NAN)==0);
    double prior=72;int increasing=1,bounded=1;
    for (double distance=72.1;distance<1000;distance+=0.1) {
        double next=BSSDragDistance(distance);if(next<prior) increasing=0;
        if(next>108 || next>distance) bounded=0;prior=next;
    }
    CHECK(increasing);CHECK(bounded);
    double slope=(BSSDragDistance(72.0001)-BSSDragDistance(71.9999))/0.0002;
    CHECK(fabs(slope-1)<0.001);
    CHECK(BSSReturnVelocity(0,100)==0);CHECK(BSSReturnVelocity(72,NAN)==0);
    CHECK(BSSReturnVelocity(72,144)==-2);CHECK(BSSReturnVelocity(-72,-144)==-2);
    CHECK(BSSReturnVelocity(72,-144)==2);CHECK(BSSReturnVelocity(-72,144)==2);
    CHECK(BSSReturnVelocity(72,10000)==-4);CHECK(BSSReturnVelocity(72,-10000)==4);
    CHECK(BSSHorizontalDirection(0,15)==0);
    CHECK(BSSHorizontalDirection(1,-50)==0);
    CHECK(BSSHorizontalDirection(8,30)==0);
    CHECK(BSSHorizontalDirection(12,12)==0);
    CHECK(BSSHorizontalDirection(12,2)==1);
    CHECK(BSSHorizontalDirection(-12,-2)==-1);
    CHECK(BSSHorizontalDirection(4,0)==1);
    CHECK(BSSHorizontalDirection(-4,0)==-1);
    CHECK(BSSHorizontalDirection(2,0)==0);
    CHECK(BSSHorizontalDirection(NAN,0)==0);
    // A one-character bubble near the right edge remains reachable, while
    // long messages keep a larger deliberate swipe distance.
    CHECK(BSSSwipeThreshold(40,160)==28);
    CHECK(BSSSwipeThreshold(40,24)<=24);
    CHECK(BSSSwipeThreshold(200,200)==64);
    CHECK(BSSSwipeThreshold(200,20)==16);
    CHECK(BSSSwipeThreshold(80,200)<BSSSwipeThreshold(200,200));
    CHECK(BSSSwipeThreshold(0,200)>=16);
    CHECK(isfinite(BSSSwipeThreshold(NAN,NAN)));
    int thresholdsValid=1;
    for (double width=24;width<=320;width+=8) for (double space=20;space<=400;space+=8) {
        double threshold=BSSSwipeThreshold(width,space);
        if (threshold<16 || threshold>64 || threshold>space) thresholdsValid=0;
    }
    CHECK(thresholdsValid);
    printf("PASS: %u motion checks; vertical rejection, horizontal direction, adaptive thresholds and spring parameters\n",checks);
    return 0;
}
