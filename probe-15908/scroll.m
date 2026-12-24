#import <WebKit/WebKit.h>
#import <AppKit/AppKit.h>
@interface _WKSessionState : NSObject
@property (nonatomic, readonly, copy) NSData *data;
- (instancetype)initWithData:(NSData *)d;
@end
@interface WKWebView (P)
@property (nonatomic, readonly) _WKSessionState *_sessionState;
- (WKNavigation *)_restoreSessionState:(_WKSessionState *)s andNavigate:(BOOL)n;
@end
@interface D : NSObject <WKNavigationDelegate>
@property int done, starts, died;
@end
@implementation D
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n { self.done++; }
- (void)webView:(WKWebView *)w didStartProvisionalNavigation:(WKNavigation *)n { self.starts++; }
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { self.died++; }
@end
static BOOL until(double s, BOOL (^ok)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:s];
    while (!ok()) { if (end.timeIntervalSinceNow < 0) return NO; [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]]; }
    return YES;
}
static WKWebView *view(D *d) {
    WKWebViewConfiguration *c = [WKWebViewConfiguration new]; c.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];
    WKWebView *w = [[WKWebView alloc] initWithFrame:NSMakeRect(0,0,800,600) configuration:c]; w.navigationDelegate = d; return w;
}
static NSString *list(WKWebView *w) {
    NSMutableArray *a = [NSMutableArray array];
    for (WKBackForwardListItem *i in w.backForwardList.backList) [a addObject:i.URL.path];
    [a addObject:[NSString stringWithFormat:@"[%@]", w.backForwardList.currentItem.URL.path]];
    for (WKBackForwardListItem *i in w.backForwardList.forwardList) [a addObject:i.URL.path];
    return [a componentsJoinedByString:@" "];
}
static BOOL go(WKWebView *w, D *d, void (^act)(void)) { int n = d.done; act(); return until(8, ^BOOL{ return d.done > n && !w.loading; }); }
static NSData *without(NSData *state, NSSet *gone) {
    NSError *e = nil; NSPropertyListFormat f = 0;
    NSMutableDictionary *root = [NSPropertyListSerialization propertyListWithData:[state subdataWithRange:NSMakeRange(4, state.length - 4)] options:NSPropertyListMutableContainers format:&f error:&e];
    NSMutableDictionary *h = root[@"SessionHistory"]; NSMutableArray *entries = h[@"SessionHistoryEntries"]; NSInteger at = [h[@"SessionHistoryCurrentIndex"] integerValue];
    NSMutableArray *kept = [NSMutableArray array]; NSInteger now = at;
    for (NSInteger i = 0; i < (NSInteger)entries.count; i++) {
        BOOL drop = i != at && [gone containsObject:[NSURL URLWithString:entries[i][@"SessionHistoryEntryURL"]].path];
        if (drop) { if (i < at) now--; } else [kept addObject:entries[i]];
    }
    h[@"SessionHistoryEntries"] = kept; h[@"SessionHistoryCurrentIndex"] = @(now);
    NSMutableData *out = [[state subdataWithRange:NSMakeRange(0, 4)] mutableCopy];
    [out appendData:[NSPropertyListSerialization dataWithPropertyList:root format:NSPropertyListBinaryFormat_v1_0 options:0 error:&e]];
    return out;
}
static NSString *js(WKWebView *w, NSString *s) {
    __block BOOL done = NO; __block NSString *r = @"?";
    [w evaluateJavaScript:s completionHandler:^(id v, NSError *e) { r = e ? @"js-error" : [v description]; done = YES; }];
    until(3, ^{ return done; }); return r;
}
static void wait_(double s) { until(s, ^{ return NO; }); }
int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[1]];
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    for (NSString *mode in @[@"nothing", @"edit"]) for (NSNumber *windowed in @[@NO, @YES]) for (int round = 0; round < 8; round++) @autoreleasepool {
        D *d = [D new]; WKWebView *w = view(d); NSWindow *win = nil;
        if (windowed.boolValue) { win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,600) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO]; win.releasedWhenClosed = NO; win.level = -1000000; win.contentView = w; [win orderBack:nil]; }
        for (NSString *p in @[@"/a", @"/b", @"/c", @"/d"]) go(w, d, ^{ [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; });
        go(w, d, ^{ [w goBack]; });
        js(w, @"document.body.innerHTML='<div style=height:4000px>';1"); wait_(0.4);
        js(w, @"scrollTo(0,700);1"); wait_(0.4);
        NSString *before = js(w, @"Math.round(scrollY)");
        if ([mode isEqual:@"edit"]) [w _restoreSessionState:[[_WKSessionState alloc] initWithData:without((NSData *)w.interactionState, [NSSet setWithArray:@[@"/b"]])] andNavigate:NO];
        wait_(0.4);
        printf("LIVE scroll %s window=%d before=%s after=%s list=%s\n", mode.UTF8String, windowed.boolValue, before.UTF8String, js(w, @"Math.round(scrollY)").UTF8String, list(w).UTF8String);
        [win orderOut:nil];
    }
    return 0;
} }
