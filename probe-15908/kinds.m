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
static NSString *cur(WKWebView *w) { NSURL *u = w.backForwardList.currentItem.URL; return [NSString stringWithFormat:@"%@%@", u.path, u.query ? [@"?" stringByAppendingString:u.query] : @""]; }
static NSString *shown(WKWebView *w) { NSURL *u = w.URL; return [NSString stringWithFormat:@"%@%@", u.path, u.query ? [@"?" stringByAppendingString:u.query] : @""]; }
static WKBackForwardListItem *kept(NSArray *items, NSSet *gone, BOOL fromEnd) {
    for (WKBackForwardListItem *i in fromEnd ? items.reverseObjectEnumerator : items.objectEnumerator) if (![gone containsObject:i]) return i;
    return nil;
}
static NSString *hits(NSString *base) { return [[NSString alloc] initWithData:[NSData dataWithContentsOfURL:[NSURL URLWithString:[base stringByAppendingString:@"/hits"]]] encoding:4]; }
int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[1]];
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    for (NSString *kind in @[@"plain", @"post", @"frames", @"hash", @"pushed", @"nostore", @"html", @"redirect"]) for (int round = 0; round < 4; round++) @autoreleasepool {
        D *d = [D new]; WKWebView *w = view(d); BOOL ready = YES;
        WKNavigation *(^load)(NSString *) = ^(NSString *p) { return [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; };
        ready &= go(w, d, ^{ load(@"/a"); }); ready &= go(w, d, ^{ load(@"/b"); });
        if ([kind isEqual:@"post"]) { ready &= go(w, d, ^{ load(@"/form"); }); ready &= go(w, d, ^{ js(w, @"document.forms[0].submit();1"); }); }
        else if ([kind isEqual:@"frames"]) { ready &= go(w, d, ^{ load(@"/frames"); }); js(w, @"document.querySelector('iframe').contentWindow.location='/inner2';1"); wait_(0.4); }
        else if ([kind isEqual:@"hash"]) { ready &= go(w, d, ^{ load(@"/c"); }); js(w, @"location.hash='part';1"); wait_(0.3); }
        else if ([kind isEqual:@"pushed"]) { ready &= go(w, d, ^{ load(@"/c"); }); js(w, @"history.pushState({n:1},'','/c2');1"); wait_(0.3); }
        else if ([kind isEqual:@"nostore"]) ready &= go(w, d, ^{ load(@"/nostore"); });
        else if ([kind isEqual:@"html"]) ready &= go(w, d, ^{ [w loadHTMLString:@"<h1>error page</h1>" baseURL:[NSURL URLWithString:[base stringByAppendingString:@"/broken"]]]; });
        else if ([kind isEqual:@"redirect"]) ready &= go(w, d, ^{ load(@"/redirect"); });
        else ready &= go(w, d, ^{ load(@"/c"); });
        js(w, @"window.mark=7;window.ev=[];for(const n of ['popstate','hashchange','pagehide','beforeunload'])addEventListener(n,()=>ev.push(n));1");
        NSString *before = hits(base), *was = list(w); int starts = d.starts;
        NSString *inner = js(w, @"document.querySelector('iframe')?.contentWindow.location.pathname ?? '-'");
        [w _restoreSessionState:[[_WKSessionState alloc] initWithData:without((NSData *)w.interactionState, [NSSet setWithArray:@[@"/b"]])] andNavigate:NO];
        [w goToBackForwardListItem:w.backForwardList.currentItem];
        wait_(0.8);
        NSString *page = js(w, @"[window.mark,ev.join('+'),location.pathname+location.hash].join(',')");
        printf("LIVE %s ready=%d loads=%d newRequests=%d loading=%d page=%s inner=%s>%s before=%s after=%s died=%d\n", kind.UTF8String, ready, d.starts - starts, hits(base).intValue - before.intValue, w.loading, page.UTF8String, inner.UTF8String, js(w, @"document.querySelector('iframe')?.contentWindow.location.pathname ?? '-'").UTF8String, was.UTF8String, list(w).UTF8String, d.died);
    }
    return 0;
} }
