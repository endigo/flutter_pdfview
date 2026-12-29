#import "Reader.h"
@import RNPdfReader;

UIView<FPVReading> *FPVCreateReader(CGRect frame) {
    return [[FPVReader alloc] initWithFrame:frame];
}

void FPVRead(NSString *source, int32_t page, NSString *password, NSString *operation, NSInteger width,
             void (^completion)(NSString *, NSString *, NSString *)) {
    [FPVTextReader read:source page:page password:password operation:operation width:width completion:completion];
}
