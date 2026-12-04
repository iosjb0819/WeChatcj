#import <Foundation/Foundation.h>
#import "BSReadingHistory.h"
#include <math.h>
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);}}while(0)
static BSSReadingMark *mark(NSString *key,double y){BSSReadingMark *m=BSSReadingMark.new;m.message=NSObject.new;m.identity=key;m.viewportY=y;return m;}
int main(void){@autoreleasepool{
    BSSReadingHistory *a=BSSReadingHistory.new,*b=BSSReadingHistory.new;
    CHECK(a.count==0);CHECK(![a commitReturn:nil]);
    BSSReadingMark *first=mark(@"one",-12),*second=mark(@"two",25);
    [a push:first];[a push:second];CHECK(a.count==2);CHECK(a.peek==second);CHECK(b.count==0);
    CHECK(![a commitReturn:first]);CHECK(a.count==2); // stale/failed returns keep history
    CHECK([a commitReturn:second]);CHECK(a.peek==first);CHECK([a commitReturn:first]);CHECK(a.count==0);
    [a push:first];[a push:mark(@"one",-11)];CHECK(a.count==1);
    [a push:mark(@"one",20)];CHECK(a.count==2); // same message, different reading position
    [a push:mark(@"invalid",NAN)];[a push:BSSReadingMark.new];CHECK(a.count==2);
    for(int i=0;i<30;i++)[b push:mark([NSString stringWithFormat:@"%d",i],i)];
    CHECK(b.count==20);
    for(int i=29;i>=10;i--){CHECK(([b.peek.identity isEqual:[NSString stringWithFormat:@"%d",i]]));CHECK([b commitReturn:b.peek]);}
    CHECK(b.count==0);CHECK(a.count==2);
    printf("PASS: %d reading history checks\n",checks);
}return 0;}
