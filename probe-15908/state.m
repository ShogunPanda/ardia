#import <WebKit/WebKit.h>
#import <AppKit/AppKit.h>
@interface D : NSObject <WKNavigationDelegate>
@property int done;
@end
@implementation D
- (void)webView:(WKWebView *)w didFinishNavigation:(WKNavigation *)n { self.done++; }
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
int main(int argc, char **argv) { @autoreleasepool {
    NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%s", argv[1]];
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    D *d = [D new]; WKWebView *w = view(d);
    for (NSString *p in @[@"/a", @"/b?q=1#x", @"/c", @"/d"]) printf("load %s %d\n", p.UTF8String, go(w, d, ^{ [w loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:p]]]]; }));
    go(w, d, ^{ [w goBack]; });
    printf("live %s\n", list(w).UTF8String);
    NSData *state = (NSData *)w.interactionState;
    printf("is data %d, header %s\n", [state isKindOfClass:NSData.class], [state subdataWithRange:NSMakeRange(0, 12)].description.UTF8String);
    NSPropertyListFormat f = 0; NSError *e = nil;
    NSDictionary *root = [NSPropertyListSerialization propertyListWithData:[state subdataWithRange:NSMakeRange(4, state.length - 4)] options:0 format:&f error:&e];
    printf("format %lu keys %s error %s\n", (unsigned long)f, [[root.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","].UTF8String, e.description.UTF8String);
    NSDictionary *h = root[@"SessionHistory"];
    for (NSString *k in h) if (![k isEqual:@"SessionHistoryEntries"]) printf("history %s = %s\n", k.UTF8String, [h[k] description].UTF8String);
    for (NSDictionary *x in h[@"SessionHistoryEntries"]) { NSMutableArray *a = [NSMutableArray array]; for (NSString *k in [x.allKeys sortedArrayUsingSelector:@selector(compare:)]) [a addObject:[x[k] isKindOfClass:NSData.class] ? [NSString stringWithFormat:@"%@=<%lu bytes>", k, (unsigned long)[x[k] length]] : [NSString stringWithFormat:@"%@=%@", k, x[k]]]; printf("entry %s\n", [a componentsJoinedByString:@" "].UTF8String); }
    for (NSArray *gone in @[@[], @[@"/a"], @[@"/b"], @[@"/d"], @[@"/a", @"/b"], @[@"/a", @"/b", @"/d"], @[@"/c"]]) {
        D *n = [D new]; WKWebView *r = view(n);
        BOOL ok = go(r, n, ^{ r.interactionState = without(state, [NSSet setWithArray:gone]); });
        NSString *restored = list(r); BOOL can = r.canGoBack; NSString *landed = @"-";
        if (can) { BOOL went = go(r, n, ^{ [r goBack]; }); landed = went ? r.URL.path : @"nothing"; }
        printf("EDIT without=%s loaded=%d list=%s canGoBack=%d back=%s\n", [gone componentsJoinedByString:@"+"].UTF8String, ok, restored.UTF8String, can, landed.UTF8String);
    }
    return 0;
} }
