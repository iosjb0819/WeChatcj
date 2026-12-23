#ifndef BS_MOTION_H
#define BS_MOTION_H
#include <math.h>
// Keep the trigger region linear. Beyond it, resistance rises continuously.
static inline double BSSDragDistance(double distance) {
    if (!isfinite(distance) || distance<=0) return 0;
    if (distance<=72) return distance;
    return 72+36*(-expm1(-(distance-72)/36));
}
// Short bubbles and touches near an edge need less travel, with a deliberate
// minimum distance so tiny horizontal jitter cannot execute message actions.
static inline double BSSSwipeThreshold(double width,double available) {
    if (!isfinite(width) || width<=0) width=160;
    if (!isfinite(available) || available<=0) available=100;
    double scaled=fmax(28,fmin(64,width*0.45));
    return fmin(scaled,fmax(16,available*0.65));
}
// UIKit spring velocity is normalized to the remaining distance to its target.
static inline double BSSReturnVelocity(double offset,double velocity) {
    if (!isfinite(offset) || !isfinite(velocity) || fabs(offset)<1) return 0;
    return fmax(-4,fmin(4,-velocity/offset));
}
// Decide once at gesture start. Vertical and diagonal motion belong to scrolling.
static inline int BSSHorizontalDirection(double x,double y) {
    if (!isfinite(x) || !isfinite(y) || fabs(x)<4 || fabs(x)<fabs(y)*1.35) return 0;
    return x<0?-1:1;
}
#endif
