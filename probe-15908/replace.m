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
int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[1]];
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    for (NSString *mode in @[@"nothing", @"relist", @"relist-sync", @"skip"]) for (int round = 0; round < 5; round++) @autoreleasepool {
        D *d = [D new]; WKWebView *w = view(d); BOOL ready = YES;
        NSArray *paths = @[@"/a", @"/b", @"/c", @"/d"];
        for (NSString *p in paths) { ready &= go(w, d, ^{ [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; }); if ([p isEqual:@"/a"]) js(w, @"window.mark='a';1"); }
        ready &= go(w, d, ^{ [w goBack]; });
        js(w, @"document.body.innerHTML='<input id=i><div style=height:4000px>';document.getElementById('i').value='kept';window.ev=[];for(const n of ['popstate','hashchange','pagehide','beforeunload','scroll'])addEventListener(n,()=>ev.push(n));1"); wait_(0.3);
        if (round % 2) js(w, @"history.replaceState({n:1},'','/c');1");
        js(w, @"scrollTo(0,700);1"); wait_(0.4); js(w, @"ev=[];1"); int starts = d.starts;
        NSMutableSet *gone = [NSMutableSet set];
        if ([mode hasPrefix:@"relist"]) [w _restoreSessionState:[[_WKSessionState alloc] initWithData:without((NSData *)w.interactionState, [NSSet setWithArray:@[@"/b"]])] andNavigate:NO];
        if ([mode isEqual:@"skip"]) for (WKBackForwardListItem *i in w.backForwardList.backList) if ([i.URL.path isEqual:@"/b"]) [gone addObject:i];
        if ([mode isEqual:@"relist-sync"]) [w goToBackForwardListItem:w.backForwardList.currentItem];
        wait_(0.5);
        NSString *page = js(w, @"[document.getElementById('i')?.value,Math.round(scrollY),ev.join('+')].join(',')"); int loads = d.starts - starts;
        js(w, @"scrollTo(0,900);1"); wait_(0.3);
        js(w, @"history.replaceState({n:2},'','/c?q=2');1"); wait_(0.3);
        NSString *url = shown(w), *item = cur(w);
        NSUInteger entries = [[NSPropertyListSerialization propertyListWithData:[(NSData *)w.interactionState subdataWithRange:NSMakeRange(4, ((NSData *)w.interactionState).length - 4)] options:0 format:nil error:nil][@"SessionHistory"][@"SessionHistoryEntries"] count];
        NSUInteger items = w.backForwardList.backList.count + 1 + w.backForwardList.forwardList.count;
        WKBackForwardListItem *b = kept(w.backForwardList.backList, gone, YES);
        BOOL went = b && go(w, d, ^{ [w goToBackForwardListItem:b]; });
        NSString *back = shown(w), *mark = js(w, @"String(window.mark)");
        WKBackForwardListItem *f = kept(w.backForwardList.forwardList, gone, NO);
        BOOL returned = f && go(w, d, ^{ [w goToBackForwardListItem:f]; });
        printf("LIVE %s state=%d ready=%d loads=%d page=%s | replaced: url=%s item=%s | entries=%lu items=%lu | back=%d %s cachedMark=%s | forward=%d %s scroll=%s state=%s list=%s died=%d\n", mode.UTF8String, round % 2, ready, loads, page.UTF8String, url.UTF8String, item.UTF8String, (unsigned long)entries, (unsigned long)items, went, back.UTF8String, mark.UTF8String, returned, shown(w).UTF8String, (wait_(0.3), js(w, @"Math.round(scrollY)")).UTF8String, js(w, @"JSON.stringify(history.state)").UTF8String, list(w).UTF8String, d.died);
    }
    return 0;
} }
