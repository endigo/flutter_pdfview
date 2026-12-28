#import <React/RCTViewComponentView.h>
#import <PdfViewSpec/PdfViewSpec.h>
#import <react/renderer/components/PdfViewSpec/ComponentDescriptors.h>
#import <react/renderer/components/PdfViewSpec/EventEmitters.h>
#import <react/renderer/components/PdfViewSpec/Props.h>
#import <react/renderer/components/PdfViewSpec/RCTComponentViewHelpers.h>
#import "RNPdfView-Swift.h"

using namespace facebook::react;

static NSString *stringFromUTF8(const std::string &value) {
    return [[NSString alloc] initWithBytes:value.data() length:value.size() encoding:NSUTF8StringEncoding];
}

@interface RNEnginePdfView : RCTViewComponentView <RCTRNEnginePdfViewViewProtocol>
@end

@implementation RNEnginePdfView {
    FPVReader *_reader;
}

+ (ComponentDescriptorProvider)componentDescriptorProvider {
    return concreteComponentDescriptorProvider<RNEnginePdfViewComponentDescriptor>();
}

- (std::shared_ptr<const RNEnginePdfViewEventEmitter>)pdfEvents {
    return std::static_pointer_cast<const RNEnginePdfViewEventEmitter>(_eventEmitter);
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _props = std::make_shared<const RNEnginePdfViewProps>();
        _reader = [[FPVReader alloc] initWithFrame:self.bounds];
        self.contentView = _reader;
        __weak RNEnginePdfView *weakSelf = self;
        _reader.onResult = ^(NSInteger request, NSString *value, NSString *code, NSString *message) {
            if (auto events = [weakSelf pdfEvents]) {
                events->onPdfResult({(int)request, value.UTF8String, code.UTF8String, message.UTF8String});
            }
        };
        _reader.onSelect = ^(NSString *action, NSInteger page, double x, double y) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfSelect({action.UTF8String, (int)page, x, y});
        };
        _reader.onProgress = ^(double loaded, double total, NSString *status) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfProgress({loaded, total, status.UTF8String});
        };
        _reader.onLoad = ^(NSInteger count) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfLoad({(int)count});
        };
        _reader.onPageChanged = ^(NSInteger page) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfPageChanged({(int)page});
        };
        _reader.onTap = ^(NSInteger page, double x, double y) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfTap({(int)page, x, y});
        };
        _reader.onError = ^(NSString *code, NSString *message) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfError({code.UTF8String, message.UTF8String});
        };
    }
    return self;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps {
    const auto &before = static_cast<const RNEnginePdfViewProps &>(*_props);
    const auto &next = static_cast<const RNEnginePdfViewProps &>(*props);
    NSString *highlights = before.highlights == next.highlights ? nil : stringFromUTF8(next.highlights);
    NSString *handles = before.handles == next.handles ? nil : stringFromUTF8(next.handles);
    [super updateProps:props oldProps:oldProps];
    const auto &pdf = static_cast<const RNEnginePdfViewProps &>(*props);
    [_reader configure:stringFromUTF8(pdf.source)
              password:pdf.hasPassword ? stringFromUTF8(pdf.password) : nil
                  page:pdf.requestedPage
               spacing:pdf.spacing
               minimum:pdf.minZoom
               maximum:pdf.maxZoom
            horizontal:pdf.horizontal
                paging:pdf.enablePaging
                   rtl:pdf.rtl
                   fit:stringFromUTF8(pdf.fitPolicy)
             doubleTap:!pdf.disableDoubleTapZoom];
    [_reader setDark:pdf.dark];
    [_reader setHighlights:highlights active:pdf.activeMatch handles:handles enabled:!pdf.disableSelection];
}

- (void)handleCommand:(const NSString *)name args:(const NSArray *)args {
    RCTRNEnginePdfViewHandleCommand(self, name, args);
}

- (void)copyText:(NSString *)text { UIPasteboard.generalPasteboard.string = text; }
- (void)query:(NSInteger)requestId operation:(NSString *)operation page:(NSInteger)page width:(NSInteger)width {
    [_reader query:requestId operation:operation page:page width:width];
}
- (void)goToPoint:(NSInteger)page x:(float)x y:(float)y { [_reader goToPoint:page x:x y:y]; }
- (void)setPage:(NSInteger)page { [_reader goToPage:page]; }
- (void)setZoom:(float)zoom { [_reader zoomTo:zoom]; }

- (void)prepareForRecycle {
    [_reader reset];
    [super prepareForRecycle];
}
@end

@interface RNPdfText : NSObject <NativePdfTextSpec>
@end

@implementation RNPdfText
+ (NSString *)moduleName { return @"NativePdfText"; }
+ (BOOL)requiresMainQueueSetup { return NO; }

- (std::shared_ptr<TurboModule>)getTurboModule:(const ObjCTurboModule::InitParams &)params {
    return std::make_shared<NativePdfTextSpecJSI>(params);
}

- (void)read:(NSString *)source page:(double)page password:(NSString *)password hasPassword:(BOOL)hasPassword
          operation:(NSString *)operation width:(double)width
            resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject {
    [FPVTextReader read:source page:(int32_t)page password:hasPassword ? password : nil
              operation:operation width:(NSInteger)width
             completion:^(NSString *text, NSString *code, NSString *message) {
        if (code) reject(code, message, nil);
        else resolve(text);
    }];
}
@end
