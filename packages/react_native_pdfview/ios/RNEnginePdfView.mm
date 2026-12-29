#import <React/RCTViewComponentView.h>
#import <PdfViewSpec/PdfViewSpec.h>
#import <react/renderer/components/PdfViewSpec/ComponentDescriptors.h>
#import <react/renderer/components/PdfViewSpec/EventEmitters.h>
#import <react/renderer/components/PdfViewSpec/Props.h>
#import <react/renderer/components/PdfViewSpec/RCTComponentViewHelpers.h>
#if __has_include(<RNPdfView/RNPdfView-Swift.h>)
#import <RNPdfView/RNPdfView-Swift.h>
#else
#import "RNPdfView-Swift.h"
#endif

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

- (int)sourceVersion { return (int)_reader.sourceVersion; }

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
            if (auto events = [weakSelf pdfEvents]) events->onPdfSelect({[weakSelf sourceVersion], action.UTF8String, (int)page, x, y});
        };
        _reader.onProgress = ^(double loaded, double total, NSString *status) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfProgress({[weakSelf sourceVersion], loaded, total, status.UTF8String});
        };
        _reader.onLoad = ^(NSInteger count) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfLoad({[weakSelf sourceVersion], (int)count});
        };
        _reader.onPageChanged = ^(NSInteger page) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfPageChanged({[weakSelf sourceVersion], (int)page});
        };
        _reader.onTap = ^(NSInteger page, double x, double y) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfTap({[weakSelf sourceVersion], (int)page, x, y});
        };
        _reader.onError = ^(NSString *code, NSString *message) {
            if (auto events = [weakSelf pdfEvents]) events->onPdfError({[weakSelf sourceVersion], code.UTF8String, message.UTF8String});
        };
    }
    return self;
}

- (void)updateProps:(const Props::Shared &)props oldProps:(const Props::Shared &)oldProps {
    const auto &before = static_cast<const RNEnginePdfViewProps &>(*_props);
    const auto &pdf = static_cast<const RNEnginePdfViewProps &>(*props);
    NSString *highlights = oldProps && before.highlights == pdf.highlights ? nil : stringFromUTF8(pdf.highlights);
    NSString *handles = oldProps && before.handles == pdf.handles ? nil : stringFromUTF8(pdf.handles);
    [super updateProps:props oldProps:oldProps];
    [_reader configure:stringFromUTF8(pdf.source)
               version:pdf.sourceVersion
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
