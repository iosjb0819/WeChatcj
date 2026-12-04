#import <Foundation/Foundation.h>
@interface BSSReadingMark : NSObject
@property(nonatomic,strong) id message;
@property(nonatomic,copy) NSString *identity;
@property(nonatomic) double viewportY;
@end
@interface BSSReadingHistory : NSObject
@property(nonatomic,readonly) NSUInteger count;
- (void)push:(BSSReadingMark *)mark;
- (BSSReadingMark *)peek;
- (BOOL)commitReturn:(BSSReadingMark *)mark;
@end
