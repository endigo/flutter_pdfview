#import "../ReaderAPI/FPVReading.h"

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT UIView<FPVReading> *FPVCreateReader(CGRect frame);
FOUNDATION_EXPORT void FPVRead(NSString *source, int32_t page, NSString * _Nullable password,
                               NSString *operation, NSInteger width,
                               void (^completion)(NSString * _Nullable, NSString * _Nullable, NSString * _Nullable));

NS_ASSUME_NONNULL_END
