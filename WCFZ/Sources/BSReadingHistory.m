#import "BSReadingHistory.h"
#include <math.h>
@implementation BSSReadingMark @end
@interface BSSReadingHistory ()
@property(nonatomic,strong) NSMutableArray<BSSReadingMark *> *marks;
@end
@implementation BSSReadingHistory
- (instancetype)init {if((self=[super init]))_marks=NSMutableArray.new;return self;}
- (NSUInteger)count {return self.marks.count;}
- (void)push:(BSSReadingMark *)mark {
    if(!mark.message || !mark.identity.length || !isfinite(mark.viewportY))return;
    BSSReadingMark *last=self.marks.lastObject;
    if([last.identity isEqual:mark.identity] && fabs(last.viewportY-mark.viewportY)<2)return;
    if(self.marks.count==20)[self.marks removeObjectAtIndex:0];
    [self.marks addObject:mark];
}
- (BSSReadingMark *)peek {return self.marks.lastObject;}
- (BOOL)commitReturn:(BSSReadingMark *)mark {
    // A failed/unfinished return never discards its history entry.
    if(!mark || mark!=self.marks.lastObject)return NO;
    [self.marks removeLastObject];return YES;
}
@end
