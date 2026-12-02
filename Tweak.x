#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdarg.h>

/* =====================================================================
   PillDotsFix — DIAGNOSTIC BUILD
   Ничего не двигает принудительно (кроме удержания точки в пилюле).
   Всё пишет в лог: кто дёргает окно индикатора, какие окна и вьюхи
   есть в SpringBoard, какой класс статус-бара на этой прошивке.
   ===================================================================== */

#pragma mark - Preferences

static float xPos     = 187.0f;
static float yPos     = 57.0f;
static float dotSize  = 15.0f;
static BOOL  enabled  = YES;

static void loadPrefs(void) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.tech.pilldotsfix"];
    if ([d objectForKey:@"xPos"])    xPos    = [d floatForKey:@"xPos"];
    if ([d objectForKey:@"yPos"])    yPos    = [d floatForKey:@"yPos"];
    if ([d objectForKey:@"size"])    dotSize = [d floatForKey:@"size"];
    if ([d objectForKey:@"enabled"]) enabled = [d boolForKey:@"enabled"];
}

#pragma mark - File logging

static FILE *gLogFile = NULL;
static NSString *gLogPath = nil;
static NSString *gTriggerPath = nil;
static NSMutableString *gBuf = nil;
static double gLastFlush = 0.0;

static BOOL plOpenLog(void) {
    if (gLogFile) return YES;
    NSArray *paths = [@[@"/var/mobile/Library/Caches/pilldotsfix.log",
                        @"/var/mobile/Library/Preferences/pilldotsfix.log",
                        @"/var/mobile/pilldotsfix.log",
                        @"/var/mobile/Documents/pilldotsfix.log",
                        @"/tmp/pilldotsfix.log",
                        @"/var/tmp/pilldotsfix.log"] arrayByAddingObject:
                      [NSTemporaryDirectory() stringByAppendingPathComponent:@"pilldotsfix.log"]];
    for (NSString *p in paths) {
        FILE *f = fopen(p.fileSystemRepresentation, "a");
        if (f) {
            gLogFile = f;
            gLogPath = p;
            gTriggerPath = [[p stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"pilldotsfix.dump"];
            return YES;
        }
    }
    return NO;
}

/* Маячок в prefs: его видно в Filza даже если записать файл не удалось.
   Файл: /var/mobile/Library/Preferences/com.tech.pilldotsfix.plist */
static void plBreadcrumb(NSString *key, NSString *value) {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:@"com.tech.pilldotsfix"];
    if (!d) return;
    [d setObject:value forKey:key];
    [d synchronize];
}

static void plFlush(void) {
    if (!gLogFile || !gBuf || gBuf.length == 0) return;
    fprintf(gLogFile, "%s", [gBuf UTF8String]);
    fflush(gLogFile);
    [gBuf setString:@""];
    gLastFlush = CFAbsoluteTimeGetCurrent();
}

static void plog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);

    NSLog(@"[PillDotsFix] %@", msg);

    if (!plOpenLog()) return;
    if (!gBuf) gBuf = [NSMutableString new];
    [gBuf appendFormat:@"%8.2f  %@\n", CFAbsoluteTimeGetCurrent(), msg];

    double now = CFAbsoluteTimeGetCurrent();
    if (now - gLastFlush > 0.2 || gBuf.length > 4096) plFlush();
}

/* =====================================================================
   Хелперы обхода вьюх
   ===================================================================== */

static NSString *plIndent(int depth) {
    return [@"" stringByPaddingToLength:(NSUInteger)(depth * 2) withString:@" " startingAtIndex:0];
}

static void plWalkView(UIView *v, int depth, NSInteger *budget) {
    if (!v || *budget <= 0 || depth > 6) return;
    (*budget)--;
    CGRect f = v.frame;
    plog(@"%@%@ frame=%.0f,%.0f %.0fx%.0f alpha=%.2f hidden=%d",
         plIndent(depth), NSStringFromClass([v class]),
         f.origin.x, f.origin.y, f.size.width, f.size.height,
         v.alpha, v.hidden);
    for (UIView *s in v.subviews) plWalkView(s, depth + 1, budget);
}

static NSArray<UIWindow *> *plAllWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return @[];
    NSMutableArray<UIWindow *> *all = [NSMutableArray array];
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in app.connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                [all addObjectsFromArray:((UIWindowScene *)scene).windows];
            }
        }
    }
    if (all.count == 0) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [all addObjectsFromArray:app.windows];
#pragma clang diagnostic pop
    }
    return all;
}

static void plDumpHierarchy(NSString *tag) {
    NSArray<UIWindow *> *ws = plAllWindows();
    plog(@"--- hierarchy %@ (%lu windows) ---", tag, (unsigned long)ws.count);
    NSInteger budget = 450;
    for (UIWindow *w in ws) {
        if (budget <= 0) break;
        plog(@"[window %@]", NSStringFromClass([w class]));
        for (UIView *s in w.subviews) plWalkView(s, 1, &budget);
    }
    plFlush();
}

static void plDumpWindows(NSString *tag) {
    plog(@"=== SNAPSHOT %@  screen=%@ ===",
         tag, NSStringFromCGRect([UIScreen mainScreen].bounds));

    NSArray<UIWindow *> *ws = plAllWindows();
    for (NSUInteger i = 0; i < ws.count; i++) {
        UIWindow *w = ws[i];
        plog(@"win[%lu] %-40@ level=%7.1f hidden=%d frame=%@ alpha=%.2f",
             (unsigned long)i, NSStringFromClass([w class]),
             w.windowLevel, w.hidden, NSStringFromCGRect(w.frame), w.alpha);
    }

    Class islandCls = NSClassFromString(@"NJIsland");
    if (islandCls) {
        id island = nil;
        if ([islandCls respondsToSelector:@selector(sharedInstance)]) {
            island = ((id (*)(id, SEL))objc_msgSend)(islandCls, @selector(sharedInstance));
        }
        if (island) {
            UIView *iv = (UIView *)island;
            plog(@"NJIsland frame=%@ center=%.1f,%.1f alpha=%.2f hidden=%d window=%@ level=%.1f",
                 NSStringFromCGRect(iv.frame), iv.center.x, iv.center.y,
                 iv.alpha, iv.hidden,
                 NSStringFromClass([[iv window] class]), [[iv window] windowLevel]);
        } else {
            plog(@"NJIsland sharedInstance = nil");
        }
    } else {
        plog(@"NJIsland class NOT FOUND");
    }

    plFlush();
}

#pragma mark - Удержание точки (как было)

static BOOL gOwnFrame = NO;
static int  gCallerBudget = 400;
static double gLastWinLog = 0.0;
static int  gWinSuppressed = 0;

@interface SBRecordingIndicatorWindow : UIWindow
@end

@interface SBRecordingIndicatorView : UIView
@end

%hook SBRecordingIndicatorWindow

- (void)setFrame:(CGRect)frame {
    if (!gOwnFrame) {
        double now = CFAbsoluteTimeGetCurrent();
        if (now - gLastWinLog > 0.15) {
            gLastWinLog = now;
            plog(@"WINDOW setFrame -> %.1f,%.1f %.1fx%.1f   (now %.1f,%.1f  level=%.1f  suppressed=%d)",
                 frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
                 self.frame.origin.x, self.frame.origin.y, self.windowLevel, gWinSuppressed);
            gWinSuppressed = 0;
            if (gCallerBudget > 0) {
                gCallerBudget--;
                NSArray *syms = [NSThread callStackSymbols];
                NSUInteger n = MIN((NSUInteger)9, syms.count);
                for (NSUInteger i = 2; i < n; i++) plog(@"   ↳ %@", syms[i]);
            }
        } else {
            gWinSuppressed++;
        }
    }
    %orig;
}

- (void)setCenter:(CGPoint)center {
    if (!gOwnFrame) plog(@"WINDOW setCenter -> %.1f,%.1f", center.x, center.y);
    %orig;
}

- (void)setTransform:(CGAffineTransform)t {
    if (!gOwnFrame) plog(@"WINDOW setTransform a=%.3f b=%.3f c=%.3f d=%.3f tx=%.3f ty=%.3f",
                         t.a, t.b, t.c, t.d, t.tx, t.ty);
    %orig;
}

- (void)setAlpha:(CGFloat)a {
    plog(@"WINDOW setAlpha -> %.2f", a);
    %orig;
}

- (void)setHidden:(BOOL)h {
    plog(@"WINDOW setHidden -> %d", h);
    %orig;
}

- (void)setWindowLevel:(CGFloat)l {
    plog(@"WINDOW setWindowLevel -> %.1f", l);
    %orig;
}

- (void)layoutSubviews {
    %orig;
    if (enabled) {
        CGRect want = CGRectMake(xPos, yPos, dotSize, dotSize);
        if (!CGRectEqualToRect(self.frame, want)) {
            gOwnFrame = YES;
            self.frame = want;
            gOwnFrame = NO;
        }
        self.layer.zPosition = 9999;
    }
}

%end

%hook SBRecordingIndicatorView

- (void)setFrame:(CGRect)frame {
    plog(@"VIEW setFrame -> %.1f,%.1f %.1fx%.1f (super=%@)",
         frame.origin.x, frame.origin.y, frame.size.width, frame.size.height,
         NSStringFromClass([self.superview class]));
    %orig;
}

- (void)setAlpha:(CGFloat)a {
    plog(@"VIEW setAlpha -> %.2f", a);
    %orig;
}

%end

#pragma mark - Безопасные хуки на NJIsland (класс не линкуется)

typedef void (*VoidIMP)(id, SEL);
typedef void (*BoolIMP)(id, SEL, BOOL);

static VoidIMP origIslandLayout = NULL;
static int gIslandLayoutLogs = 120;

static void islandLayout(id self, SEL _cmd) {
    if (origIslandLayout) origIslandLayout(self, _cmd);
    if (gIslandLayoutLogs > 0) {
        gIslandLayoutLogs--;
        UIView *v = (UIView *)self;
        plog(@"NJIsland layout frame=%@ center=%.1f,%.1f", NSStringFromCGRect(v.frame), v.center.x, v.center.y);
    }
}

static BoolIMP origSetExpanded = NULL;

static void islandSetExpanded(id self, SEL _cmd, BOOL expanded) {
    plog(@"NJIsland setExpanded:%d", expanded);
    if (origSetExpanded) origSetExpanded(self, _cmd, expanded);
}

static VoidIMP origCollapse = NULL;

static void islandCollapse(id self, SEL _cmd) {
    plog(@"NJIsland collapse");
    if (origCollapse) origCollapse(self, _cmd);
}

static void plHookIslandMethod(NSString *sel, IMP newImp, IMP *outOrig) {
    Class c = NSClassFromString(@"NJIsland");
    if (!c) { plog(@"NJIsland class NOT FOUND (hook %@)", sel); return; }
    Method m = class_getInstanceMethod(c, NSSelectorFromString(sel));
    if (!m) { plog(@"NJIsland has no -%@", sel); return; }
    *outOrig = method_setImplementation(m, newImp);
    plog(@"hooked NJIsland -%@", sel);
}

#pragma mark - Триггер дампа из файла

static void plStartWatchdog(void) {
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(src, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                              2 * NSEC_PER_SEC, 500 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(src, ^{
        if (!gTriggerPath) return;
        if ([[NSFileManager defaultManager] fileExistsAtPath:gTriggerPath]) {
            [[NSFileManager defaultManager] removeItemAtPath:gTriggerPath error:nil];
            plog(@"### trigger fired");
            plDumpWindows(@"trigger");
            plDumpHierarchy(@"trigger");
        }
    });
    dispatch_resume(src);
}

#pragma mark - Запуск

/* Визуальный маячок: красный квадрат в левом верхнем углу на 8 секунд.
   Если его видно после respring — dylib точно загрузился. */
static void plShowBeacon(void) {
    UIWindow *w = [[UIWindow alloc] initWithFrame:CGRectMake(0, 0, 44, 44)];
    w.windowLevel = 10000000;
    w.backgroundColor = [UIColor redColor];
    w.hidden = NO;

    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(44, 4, 220, 26)];
    lbl.text = @"PillDotsFix LOADED";
    lbl.textColor = [UIColor redColor];
    lbl.font = [UIFont boldSystemFontOfSize:15];
    lbl.backgroundColor = [UIColor blackColor];
    [w addSubview:lbl];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        w.hidden = YES;
    });
}

%hook SpringBoard

- (void)applicationDidFinishLaunching:(id)application {
    %orig;

    plBreadcrumb(@"plLastLaunch",
                 [NSString stringWithFormat:@"%.0f", CFAbsoluteTimeGetCurrent()]);
    plBreadcrumb(@"plLogPath", gLogPath ?: @"(none)");

    plog(@"=================================================");
    plog(@"PillDotsFix DIAGNOSTIC start  log=%@", gLogPath ?: @"(none)");
    plog(@"screen=%@ scale=%.2f  model=%@", NSStringFromCGRect([UIScreen mainScreen].bounds),
         [UIScreen mainScreen].scale, [[UIDevice currentDevice] model]);

    loadPrefs();
    plog(@"prefs x=%.1f y=%.1f size=%.1f enabled=%d", xPos, yPos, dotSize, enabled);

    plHookIslandMethod(@"layoutSubviews", (IMP)islandLayout, (IMP *)&origIslandLayout);
    plHookIslandMethod(@"setExpanded:", (IMP)islandSetExpanded, (IMP *)&origSetExpanded);
    plHookIslandMethod(@"collapse", (IMP)islandCollapse, (IMP *)&origCollapse);

    for (NSNumber *n in @[@3.0, @8.0, @20.0, @60.0]) {
        double d = n.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            NSString *tag = [NSString stringWithFormat:@"t=%.0fs", d];
            plBreadcrumb(@"plSnapshot", tag);
            plDumpWindows(tag);
            if (d < 10.0) plDumpHierarchy(tag);
        });
    }

    plStartWatchdog();

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        plShowBeacon();
    });
}

%end

%ctor {
    plBreadcrumb(@"plCtor", @"loaded");

    if (!plOpenLog()) {
        plBreadcrumb(@"plLogPath", @"(FAILED to open)");
        NSLog(@"[PillDotsFix] cannot open any log file");
    } else {
        plBreadcrumb(@"plLogPath", gLogPath);
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:gLogPath error:nil];
        if ([attrs fileSize] > 2 * 1024 * 1024) {
            [[NSFileManager defaultManager] removeItemAtPath:gLogPath error:nil];
            fclose(gLogFile);
            gLogFile = NULL;
            plOpenLog();
        }
        plog(@"### tweak loaded, log file = %@", gLogPath);
    }

    loadPrefs();
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                    (CFNotificationCallback)loadPrefs,
                                    CFSTR("com.tech.pilldotsfix/prefs"), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}
