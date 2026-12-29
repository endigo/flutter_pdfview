#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_UI_ACTOR
@protocol FPVReading <NSObject>
@property (nonatomic, readonly) NSInteger sourceVersion;
@property (nonatomic, copy, nullable) void (^onProgress)(double loaded, double total, NSString *status);
@property (nonatomic, copy, nullable) void (^onLoad)(NSInteger count);
@property (nonatomic, copy, nullable) void (^onPageChanged)(NSInteger page);
@property (nonatomic, copy, nullable) void (^onError)(NSString *code, NSString *message);
@property (nonatomic, copy, nullable) void (^onTap)(NSInteger page, double x, double y);
@property (nonatomic, copy, nullable) void (^onResult)(NSInteger request, NSString *value, NSString *code, NSString *message);
@property (nonatomic, copy, nullable) void (^onSelect)(NSString *action, NSInteger page, double x, double y);

- (void)configure:(NSString *)source version:(NSInteger)version password:(nullable NSString *)password
             page:(NSInteger)page spacing:(CGFloat)spacing minimum:(CGFloat)minimum maximum:(CGFloat)maximum
       horizontal:(BOOL)horizontal paging:(BOOL)paging rtl:(BOOL)rtl fit:(NSString *)fit doubleTap:(BOOL)doubleTap;
- (void)setDark:(BOOL)dark;
- (void)setHighlights:(nullable NSString *)highlights active:(NSInteger)active
              handles:(nullable NSString *)handles enabled:(BOOL)enabled;
- (void)query:(NSInteger)request operation:(NSString *)operation page:(NSInteger)page width:(NSInteger)width;
- (void)goToPoint:(NSInteger)page x:(CGFloat)x y:(CGFloat)y NS_SWIFT_NAME(goToPoint(_:x:y:));
- (void)goToPage:(NSInteger)page NS_SWIFT_NAME(go(to:));
- (void)zoomTo:(CGFloat)value NS_SWIFT_NAME(zoom(to:));
- (void)reset;
@end

NS_ASSUME_NONNULL_END
