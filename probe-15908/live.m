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
    for (NSArray *gone in @[@[], @[@"/a"], @[@"/b"], @[@"/d"], @[@"/a", @"/b", @"/d"]]) for (NSString *then in @[@"back", @"forward", @"push", @"link"]) for (int round = 0; round < 3; round++) @autoreleasepool {
        D *d = [D new]; WKWebView *w = view(d); BOOL ready = YES;
        for (NSString *p in @[@"/a", @"/b", @"/c", @"/d"]) ready &= go(w, d, ^{ [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; });
        ready &= go(w, d, ^{ [w goBack]; });
        js(w, @"document.body.innerHTML='<input id=i><a id=l href=/l>l</a><div style=height:4000px>';document.getElementById('i').value='kept';scrollTo(0,700);window.mark=7;1");
        wait_(0.1);
        int starts = d.starts;
        [w _restoreSessionState:[[_WKSessionState alloc] initWithData:without((NSData *)w.interactionState, [NSSet setWithArray:gone])] andNavigate:NO];
        wait_(0.3);
        NSString *now = list(w), *page = js(w, @"[window.mark,document.getElementById('i').value,Math.round(scrollY)].join(',')");
        BOOL can = w.canGoBack, fwd = w.canGoForward; int loads = d.starts - starts; NSString *next = @"-";
        if ([then isEqual:@"back"] && can) next = go(w, d, ^{ [w goBack]; }) ? list(w) : @"nothing";
        if ([then isEqual:@"forward"] && fwd) next = go(w, d, ^{ [w goForward]; }) ? list(w) : @"nothing";
        if ([then isEqual:@"push"]) { js(w, @"history.pushState({},'','/pushed');1"); wait_(0.3); next = list(w); js(w, @"history.back();1"); wait_(0.4); next = [NSString stringWithFormat:@"%@ then %@ mark=%@", next, list(w), js(w, @"window.mark")]; }
        if ([then isEqual:@"link"]) { next = go(w, d, ^{ js(w, @"document.getElementById('l').click();1"); }) ? list(w) : @"nothing"; }
        printf("LIVE without=%s ready=%d list=%s back=%d forward=%d loads=%d page=%s died=%d | %s: %s\n", [gone componentsJoinedByString:@"+"].UTF8String, ready, now.UTF8String, can, fwd, loads, page.UTF8String, d.died, then.UTF8String, next.UTF8String);
    }
    return 0;
} }
