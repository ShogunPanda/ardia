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
    NSDictionary *acts = @{@"listen": @"", @"cancel": @"e.preventDefault();", @"intercept": @"if(e.canIntercept)e.intercept({handler:async()=>{}});", @"cancel-stop": @"e.preventDefault();"};
    for (NSString *mode in @[@"listen", @"cancel", @"intercept", @"cancel-stop"]) for (NSNumber *active in @[@NO, @YES]) for (int round = 0; round < 4; round++) @autoreleasepool {
        D *d = [D new]; WKWebView *w = view(d); BOOL ready = YES;
        for (NSString *p in @[@"/a", @"/b", @"/c"]) ready &= go(w, d, ^{ [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; });
        NSString *setup = [NSString stringWithFormat:@"window.ev=[];document.body.innerHTML='<input id=i>';document.getElementById('i').value='kept';if(window.navigation)navigation.addEventListener('navigate',e=>{ev.push('navigate:'+e.navigationType+':cancelable='+e.cancelable);if(!window.armed)return;%@});addEventListener('popstate',()=>ev.push('popstate'));window.armed=1;", acts[mode]];
        if (active.boolValue) js(w, [setup stringByAppendingString:@"1"]);
        else { [w callAsyncJavaScript:@"const s=document.createElement('script');s.textContent=code;document.head.append(s);" arguments:@{@"code": setup} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil]; wait_(0.3); }
        wait_(0.2); int starts = d.starts;
        [w _restoreSessionState:[[_WKSessionState alloc] initWithData:without((NSData *)w.interactionState, [NSSet setWithArray:@[@"/b"]])] andNavigate:NO];
        [w goToBackForwardListItem:w.backForwardList.currentItem];
        wait_(0.6); BOOL stuck = w.loading;
        if ([mode isEqual:@"cancel-stop"] && w.loading) { [w stopLoading]; wait_(0.3); }
        BOOL after = w.loading; int loads = d.starts - starts;
        NSString *seen = js(w, @"[typeof navigation,document.getElementById('i')?.value,ev.join('+')].join(',')"); js(w, @"window.armed=0;1");
        js(w, @"history.replaceState({n:2},'','/c?q=2');1"); wait_(0.3);
        NSString *control = js(w, @"ev.slice(-1)[0]"); NSString *item = cur(w); BOOL went = go(w, d, ^{ [w goBack]; });
        printf("LIVE %s active=%d ready=%d loads=%d loading=%d>%d seen=%s | replaced item=%s control=%s | back=%d %s died=%d\n", mode.UTF8String, active.boolValue, ready, loads, stuck, after, seen.UTF8String, item.UTF8String, control.UTF8String, went, shown(w).UTF8String, d.died);
    }
    return 0;
} }
