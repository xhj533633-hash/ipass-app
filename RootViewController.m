#import "RootViewController.h"
#import <QuartzCore/QuartzCore.h>

// v3.8 diagnostic breadcrumbs (see AppDelegate.m)
static void IPDiagStage(NSString *stage) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *path = [dir stringByAppendingPathComponent:@"ipass-diag.txt"];
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], stage];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) { [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
    [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile];
}

// v3.0: native Liquid Glass, monochrome (no brand accent colour).
// Glass lives only on the floating control layer (tab capsule, add
// button, card menu buttons); cards are content and stay opaque.
// True glass is created by reflection (bare alloc/init + KVC, the
// verified path); older systems fall back to a system material blur,
// and Reduce Transparency falls back to an opaque system background.
// Nothing is layered on top of true glass: no fake highlight, no
// border, no white wash -- the material's own refraction is the look.
static UIVisualEffect *IPGlassEffectWithTint(UIColor *tint) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    if (glassClass) {
        id glass = [[glassClass alloc] init];
        if (glass) {
            @try {
                if ([glass respondsToSelector:NSSelectorFromString(@"setStyle:")]) {
                    [glass setValue:@0 forKey:@"style"]; // 0 = regular
                }
                if ([glass respondsToSelector:NSSelectorFromString(@"setInteractive:")]) {
                    [glass setValue:@YES forKey:@"interactive"];
                }
                if ([glass respondsToSelector:NSSelectorFromString(@"setTintColor:")]) {
                    [glass setValue:tint forKey:@"tintColor"];
                }
                if ([glass isKindOfClass:[UIVisualEffect class]]) {
                    return glass;
                }
            } @catch (NSException *e) {}
        }
    }
    if (@available(iOS 13.0, *)) {
        return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleExtraLight];
}

static void IPApplyGlassTint(UIVisualEffectView *view, UIColor *tint) {
    if (UIAccessibilityIsReduceTransparencyEnabled()) {
        view.effect = nil;
        view.backgroundColor = [UIColor secondarySystemBackgroundColor];
    } else {
        view.backgroundColor = [UIColor clearColor];
        view.effect = IPGlassEffectWithTint(tint);
    }
}

static void IPApplyGlass(UIVisualEffectView *view) {
    IPApplyGlassTint(view, [UIColor colorWithWhite:0.5 alpha:0.04]);
}

static UIVisualEffectView *IPMakeGlassViewTint(CGFloat cornerRadius, UIColor *tint) {
    UIVisualEffectView *view = [[UIVisualEffectView alloc] initWithEffect:nil];
    IPApplyGlassTint(view, tint);
    view.layer.cornerRadius = cornerRadius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.clipsToBounds = YES;
    view.contentView.layer.cornerRadius = cornerRadius;
    view.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    view.contentView.clipsToBounds = YES;
    return view;
}

static UIVisualEffectView *IPMakeGlassView(CGFloat cornerRadius) {
    return IPMakeGlassViewTint(cornerRadius,
                               [UIColor colorWithWhite:0.5 alpha:0.04]);
}

// SF Symbol bounce via reflection (iOS 17+); guarded so an unknown
// effect class can never crash -- worst case the icon swaps plainly.
static void IPAddSymbolBounce(UIView *view) {
    if (!view || UIAccessibilityIsReduceMotionEnabled()) return;
    @try {
        Class effectCls = NSClassFromString(@"NSSymbolBounceEffect");
        SEL addSel = NSSelectorFromString(@"addSymbolEffect:options:animated:");
        if (!effectCls || ![view respondsToSelector:addSel]) return;
        id effect = nil;
        SEL factory = NSSelectorFromString(@"bounceEffect");
        if ([effectCls respondsToSelector:factory]) {
            NSInvocation *make = [NSInvocation
                invocationWithMethodSignature:
                    [effectCls methodSignatureForSelector:factory]];
            make.target = effectCls;
            make.selector = factory;
            [make invoke];
            void *ret = NULL;
            [make getReturnValue:&ret];
            effect = (__bridge id)ret;
        }
        if (!effect) effect = [[effectCls alloc] init];
        if (!effect) return;
        NSMethodSignature *sig = [view methodSignatureForSelector:addSel];
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = view;
        inv.selector = addSel;
        [inv setArgument:&effect atIndex:2];
        id options = nil;
        [inv setArgument:&options atIndex:3];
        BOOL animated = YES;
        [inv setArgument:&animated atIndex:4];
        [inv invoke];
    } @catch (NSException *e) {}
}

static NSString * const kStoreKey = @"ipass_tabs_v1";
static NSString * const kLastTabKey = @"ipass_last_tab";
static const CGFloat kCardHeight = 128.0;
static const CGFloat kRowHeight = 56.0;
static const CGFloat kCapsuleHeight = 54.0;

@interface RootViewController () <UITextFieldDelegate, UIContextMenuInteractionDelegate, UIGestureRecognizerDelegate>
@property (strong, nonatomic) UIScrollView *scrollView;
@property (strong, nonatomic) UIView *tabBar;
@property (strong, nonatomic) UIScrollView *tabScroll;
@property (strong, nonatomic) NSMutableArray<NSMutableDictionary *> *tabs;
@property (assign, nonatomic) NSInteger tab;
@property (assign, nonatomic) CGFloat lastWidth;
@property (assign, nonatomic) BOOL keyboardUp;
@property (assign, nonatomic) BOOL dataLoaded;
@property (strong, nonatomic) NSMutableArray<UIView *> *cardViews;
@property (weak, nonatomic) UIView *draggingCard;
@property (assign, nonatomic) NSInteger draggingIndex;
@property (assign, nonatomic) CGFloat dragGrabOffsetY;
@property (assign, nonatomic) CGPoint dragTouchInView;
@property (strong, nonatomic) NSTimer *dragScrollTimer;
@property (strong, nonatomic) UIView *searchBar;
@property (strong, nonatomic) UITextField *searchField;
@property (copy, nonatomic) NSString *searchText;
@property (strong, nonatomic) UIVisualEffectView *privacyBlur;
@property (assign, nonatomic) CGFloat bottomInsetBase;
@property (assign, nonatomic) BOOL editingAll; // v2.4: unified edit mode (top-right toggle)
@property (strong, nonatomic) UIBarButtonItem *editBarItem;
@property (strong, nonatomic) UIButton *addFabButton; // glass plus, fixed at screen bottom
@property (strong, nonatomic) UIVisualEffectView *tabGlass;
@property (strong, nonatomic) UIVisualEffectView *fabGlass;
@property (strong, nonatomic) UIViewPropertyAnimator *pillAnimator;
@end

@implementation RootViewController

- (UIColor *)pageBackgroundColor {
    // v2.0 (Apple-design redesign): semantic system color, adapts to Dark Mode
    // and increased-contrast automatically instead of hard-coded light values
    if (@available(iOS 13.0, *)) {
        return [UIColor systemGroupedBackgroundColor];
    }
    return [UIColor colorWithWhite:0.95 alpha:1.0];
}

// v3.0: monochrome native palette. The selected tab is a system
// background lens with a label-colour title (inverts in Dark Mode);
// everything else is label / secondaryLabel semantic colours.
- (UIColor *)selectedTabPillColor {
    // v3.4 (user's screenshot vs Photos tab bar): white lens on the
    // near-white glass capsule was invisible; native selected pill
    // is a clear light gray -- secondarySystemFill is that gray and
    // adapts in dark mode
    return [UIColor secondarySystemFillColor];
}

// Interruptible system spring; Reduce Motion lands instantly.
- (void)springAnimateWithDuration:(NSTimeInterval)duration
                       animations:(void (^)(void))animations
                       completion:(void (^)(BOOL finished))completion {
    if (UIAccessibilityIsReduceMotionEnabled()) {
        if (animations) animations();
        if (completion) completion(YES);
        return;
    }
    UIViewPropertyAnimator *animator =
        [[UIViewPropertyAnimator alloc] initWithDuration:duration
                                            dampingRatio:0.85
                                              animations:animations];
    if (completion) {
        [animator addCompletion:^(UIViewAnimatingPosition finalPosition) {
            completion(finalPosition == UIViewAnimatingPositionEnd);
        }];
    }
    [animator startAnimation];
}

// Crossfade a card rebuild (add / delete / move / edit toggle) the
// system way: snapshot the old list, rebuild, fade the snapshot out.
- (void)rebuildCardsWithCrossfade {
    if (UIAccessibilityIsReduceMotionEnabled() || !self.scrollView.window) {
        [self rebuildCards];
        return;
    }
    UIView *snapshot = [self.scrollView snapshotViewAfterScreenUpdates:NO];
    snapshot.frame = self.scrollView.frame;
    snapshot.userInteractionEnabled = NO;
    [self.view insertSubview:snapshot aboveSubview:self.scrollView];
    [self rebuildCards];
    [self.view bringSubviewToFront:self.tabBar];
    [self.view bringSubviewToFront:self.addFabButton];
    [UIView animateWithDuration:0.28
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ snapshot.alpha = 0; }
                     completion:^(BOOL finished) {
                         [snapshot removeFromSuperview];
                     }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"";
    self.view.backgroundColor = [self pageBackgroundColor];
    self.editingAll = NO;
    IPDiagStage(@"viewDidLoad start");
    [self loadTabs];
    IPDiagStage([NSString stringWithFormat:@"loadTabs ok tabs=%lu tab=%ld",
                 (unsigned long)self.tabs.count, (long)self.tab]);

    // v2.2 (user's call): no title text in the nav bar — just the one button
    if (@available(iOS 11.0, *)) {
        self.navigationController.navigationBar.prefersLargeTitles = NO;
    }

    // v3.0: the edit toggle is a plain system bar button item; on
    // iOS 26 the system gives it the Liquid Glass circle and morph
    // animation itself. Monochrome label tint, pencil while browsing
    // and a checkmark while editing.
    self.navigationController.navigationBar.tintColor = [UIColor labelColor];
    UIBarButtonItem *editItem = [[UIBarButtonItem alloc]
        initWithImage:[self symbolImageNamed:@"square.and.pencil" pointSize:17]
                style:UIBarButtonItemStylePlain
               target:self
               action:@selector(onEditToggle)];
    editItem.tintColor = [UIColor labelColor];
    editItem.accessibilityLabel = @"编辑";
    self.navigationItem.rightBarButtonItem = editItem;
    self.editBarItem = editItem;

    // v3.0: the add button is a true-glass circle (54pt) fixed at the
    // bottom-right, clear of the cards; framed in viewDidLayoutSubviews.
    // Press feedback moves only the icon, never the glass layer.
    UIButton *fab = [UIButton buttonWithType:UIButtonTypeCustom];
    fab.accessibilityLabel = @"添加账号";
    IPDiagStage(@"before fab glass");
    self.fabGlass = IPMakeGlassView(27);
    IPDiagStage(@"fab glass ok");
    self.fabGlass.userInteractionEnabled = NO;
    self.fabGlass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [fab addSubview:self.fabGlass];
    UIImageView *plusIcon = [[UIImageView alloc]
        initWithImage:[self symbolImageNamed:@"plus" pointSize:20]];
    plusIcon.tintColor = [UIColor labelColor];
    plusIcon.tag = 7100;
    plusIcon.userInteractionEnabled = NO;
    [fab addSubview:plusIcon];
    [fab addTarget:self action:@selector(onAdd) forControlEvents:UIControlEventTouchUpInside];
    [fab addTarget:self action:@selector(onFabTouchDown:)
        forControlEvents:UIControlEventTouchDown];
    [fab addTarget:self action:@selector(onFabTouchUp:)
        forControlEvents:UIControlEventTouchUpInside |
                         UIControlEventTouchUpOutside |
                         UIControlEventTouchCancel];
    [self.view addSubview:fab];
    self.addFabButton = fab;

    self.tabBar = [[UIView alloc] init];
    self.tabBar.backgroundColor = [UIColor clearColor];
    [self.view addSubview:self.tabBar];

    // v3.0: the tab capsule is true Liquid Glass; the tab buttons
    // scroll inside its content view. (v3.5/v3.6 glass pill crashed
    // on device both nested and as a sibling; v3.7 reverts the pill
    // to the v3.4 flat fill and this structure to v3.4 exactly --
    // user's call: no need for both to be glass.)
    IPDiagStage(@"before capsule glass");
    self.tabGlass = IPMakeGlassView(kCapsuleHeight / 2.0);
    IPDiagStage(@"capsule glass ok");
    [self.tabBar addSubview:self.tabGlass];

    self.tabScroll = [[UIScrollView alloc] init];
    self.tabScroll.clipsToBounds = YES;
    self.tabScroll.showsHorizontalScrollIndicator = NO;
    self.tabScroll.showsVerticalScrollIndicator = NO;
    self.tabScroll.alwaysBounceHorizontal = YES;
    [self.tabGlass.contentView addSubview:self.tabScroll];

    // no visible "+ 新标签" button (removed v1.11): creating a tab lives in
    // the long-press menu on any tab — and, since v1.12, long-pressing the
    // bar's blank area pops the same entry up too
    UILongPressGestureRecognizer *barLong = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                          action:@selector(onTabBarLongPress:)];
    barLong.minimumPressDuration = 0.4;
    barLong.delegate = self;
    [self.tabBar addGestureRecognizer:barLong];

    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];
    // Cards must stay under the floating glass capsule / add button.
    [self.view bringSubviewToFront:self.tabBar];
    [self.view bringSubviewToFront:self.addFabButton];

    // v3.0: system scroll-edge fade where cards meet the glass
    // capsule (iOS 26 UIScrollEdgeEffect, reflection; the effects are
    // system-owned, touching the getter materialises the soft fade).
    if (NSClassFromString(@"UIScrollEdgeEffect")) {
        for (NSString *key in @[@"topEdgeEffect", @"bottomEdgeEffect"]) {
            @try {
                (void)[self.scrollView valueForKey:key];
            } @catch (NSException *e) {}
        }
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(reduceTransparencyChanged:)
                                                 name:UIAccessibilityReduceTransparencyStatusDidChangeNotification
                                               object:nil];

    // v2.2 (user's call): the search field is gone again; its filtering code
    // stays dormant (searchText is never set, so nothing is ever filtered)

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
    // password-app hygiene: blur the screen in the app switcher
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

// Press feedback on touch-down; only the icon scales, the glass
// layer itself is never scaled or faded.
- (void)onFabTouchDown:(UIButton *)sender {
    UIView *icon = [sender viewWithTag:7100];
    [self springAnimateWithDuration:0.18 animations:^{
        icon.transform = CGAffineTransformMakeScale(0.9, 0.9);
    } completion:nil];
}

- (void)onFabTouchUp:(UIButton *)sender {
    UIView *icon = [sender viewWithTag:7100];
    [self springAnimateWithDuration:0.3 animations:^{
        icon.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)reduceTransparencyChanged:(NSNotification *)note {
    IPApplyGlass(self.tabGlass);
    IPApplyGlass(self.fabGlass);
    [self rebuildCards]; // card menu buttons pick the new material up
}

#pragma mark - Privacy shield

- (void)appWillResignActive:(NSNotification *)note {
    if (self.privacyBlur || !self.view.window) { return; }
    UIBlurEffect *blur = nil;
    if (@available(iOS 13.0, *)) {
        blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial];
    } else {
        blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleLight];
    }
    self.privacyBlur = [[UIVisualEffectView alloc] initWithEffect:blur];
    self.privacyBlur.frame = self.view.bounds;
    self.privacyBlur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:self.privacyBlur];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    [self.privacyBlur removeFromSuperview];
    self.privacyBlur = nil;
}

#pragma mark - Search

- (void)onSearchChanged:(UITextField *)field {
    self.searchText = field.text ?: @"";
    [self rebuildCards];
    [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.adjustedContentInset.top) animated:NO];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat top = 0;
    if (@available(iOS 11.0, *)) {
        top = self.view.safeAreaInsets.top;
    }

    // v2.2 (user's call): the glass capsule bar sits at the top again, in its
    // own strip under the nav bar, exactly where v1.x had it — only the
    // material and colours are the new ones
    CGFloat barBlock = kCapsuleHeight + 14;
    self.tabBar.frame = CGRectMake(0, top, w, barBlock);
    self.tabGlass.frame = CGRectMake(18, 7, w - 36, kCapsuleHeight);
    self.tabScroll.frame = self.tabGlass.bounds;
    self.tabScroll.layer.cornerRadius = kCapsuleHeight / 2.0;
    self.tabScroll.layer.cornerCurve = kCACornerCurveContinuous;

    // content starts under the top capsule strip and runs to the screen bottom
    CGFloat scrollTop = top + barBlock;
    self.scrollView.frame = CGRectMake(0, scrollTop, w, h - scrollTop);
    self.bottomInsetBase = 18;
    if (!self.keyboardUp) {
        UIEdgeInsets insets = self.scrollView.contentInset;
        insets.bottom = self.bottomInsetBase;
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    }

    if (self.addFabButton) {
        CGFloat fabBottom = 0;
        if (@available(iOS 11.0, *)) { fabBottom = self.view.safeAreaInsets.bottom; }
        self.addFabButton.frame = CGRectMake(w - 54 - 20, h - fabBottom - 54 - 12, 54, 54);
        self.fabGlass.frame = self.addFabButton.bounds;
        UIView *plusIcon = [self.addFabButton viewWithTag:7100];
        plusIcon.center = CGPointMake(27, 27);
        [self.view bringSubviewToFront:self.addFabButton];
    }

    if (fabs(w - self.lastWidth) > 0.5) {
        self.lastWidth = w;
        static BOOL diagDone = NO;
        if (!diagDone) IPDiagStage(@"layout rebuildTabs start");
        [self rebuildTabs];
        if (!diagDone) IPDiagStage(@"rebuildTabs ok, rebuildCards start");
        [self rebuildCards];
        if (!diagDone) { IPDiagStage(@"rebuildCards ok"); diagDone = YES; }
    }
}

#pragma mark - Data

- (NSMutableDictionary *)sanitizedItem:(id)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) { return nil; }
    NSMutableDictionary *d = [entry mutableCopy];
    if (![d[@"name"] isKindOfClass:[NSString class]]) d[@"name"] = @"";
    if (![d[@"account"] isKindOfClass:[NSString class]]) d[@"account"] = @"";
    if (![d[@"password"] isKindOfClass:[NSString class]]) d[@"password"] = @"";
    return d;
}

- (NSMutableDictionary *)makeTabWithName:(NSString *)name items:(NSMutableArray *)items {
    return [@{@"name": name ?: @"", @"items": items ?: [NSMutableArray array]} mutableCopy];
}

- (void)loadTabs {
    self.tabs = [NSMutableArray array];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSArray *savedTabs = [defaults arrayForKey:kStoreKey];
    if ([savedTabs isKindOfClass:[NSArray class]] && savedTabs.count > 0) {
        for (id tabEntry in savedTabs) {
            if (![tabEntry isKindOfClass:[NSDictionary class]]) { continue; }
            NSString *name = [tabEntry[@"name"] isKindOfClass:[NSString class]] ? tabEntry[@"name"] : @"";
            NSMutableArray *items = [NSMutableArray array];
            if ([tabEntry[@"items"] isKindOfClass:[NSArray class]]) {
                for (id entry in tabEntry[@"items"]) {
                    NSMutableDictionary *d = [self sanitizedItem:entry];
                    if (d) { [items addObject:d]; }
                }
            }
            [self.tabs addObject:[self makeTabWithName:name items:items]];
        }
    }
    if (self.tabs.count == 0) {
        for (NSString *name in @[@"常用", @"社交", @"购物支付", @"游戏"]) {
            [self.tabs addObject:[self makeTabWithName:name items:[NSMutableArray array]]];
        }
        [self saveTabs];
    }
    NSInteger last = [defaults integerForKey:kLastTabKey];
    self.tab = MAX(0, MIN(last, (NSInteger)self.tabs.count - 1));
    self.dataLoaded = YES;
}

- (void)saveTabs {
    [[NSUserDefaults standardUserDefaults] setObject:self.tabs forKey:kStoreKey];
}

- (void)saveLastTab {
    [[NSUserDefaults standardUserDefaults] setInteger:self.tab forKey:kLastTabKey];
}

- (NSMutableArray<NSMutableDictionary *> *)currentItems {
    if (self.tab < 0 || self.tab >= (NSInteger)self.tabs.count) {
        return [NSMutableArray array];
    }
    NSMutableArray *items = self.tabs[self.tab][@"items"];
    if (![items isKindOfClass:[NSMutableArray class]]) {
        items = [items mutableCopy];
        self.tabs[self.tab][@"items"] = items;
    }
    return items;
}

- (NSString *)tabNameAtIndex:(NSInteger)index {
    NSString *name = self.tabs[index][@"name"];
    return name.length > 0 ? name : @"未命名";
}

#pragma mark - Tab bar

- (void)rebuildTabs {
    for (UIView *sub in [self.tabScroll.subviews copy]) {
        [sub removeFromSuperview];
    }
    CGFloat x = 6;
    CGFloat btnH = 42;
    CGFloat barH = self.tabScroll.bounds.size.height > 0 ? self.tabScroll.bounds.size.height : kCapsuleHeight;
    CGFloat btnY = (barH - btnH) / 2.0;
    UIButton *selectedBtn = nil;

    for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
        BOOL selected = (i == self.tab);
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        [btn setTitle:[self tabNameAtIndex:i] forState:UIControlStateNormal];
        btn.titleLabel.font = selected ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
                                       : [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        [btn setTitleColor:selected ? [UIColor labelColor] : [UIColor secondaryLabelColor]
                  forState:UIControlStateNormal];
        btn.backgroundColor = [UIColor clearColor]; // selection is shown by the sliding pill behind the buttons
        btn.layer.cornerRadius = btnH / 2.0;
        btn.tag = i;
        [btn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];

        CGSize sz = [btn.titleLabel.text sizeWithAttributes:@{NSFontAttributeName: btn.titleLabel.font}];
        CGFloat bw = ceil(sz.width) + 32;
        btn.frame = CGRectMake(x, btnY, bw, btnH);
        [self.tabScroll addSubview:btn];

        UIContextMenuInteraction *menu = [[UIContextMenuInteraction alloc] initWithDelegate:self];
        [btn addInteraction:menu];

        if (selected) {
            selectedBtn = btn;
        }
        x += bw + 6;
    }

    // Selection pill: native light gray (secondarySystemFill, like
    // Photos' Library/Collections selected segment), flat fill
    // gliding behind the buttons. v3.4 form, restored in v3.7.
    if (selectedBtn) {
        UIView *pill = [[UIView alloc] initWithFrame:selectedBtn.frame];
        pill.backgroundColor = [self selectedTabPillColor];
        pill.layer.cornerRadius = btnH / 2.0;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        pill.tag = 9000;
        pill.userInteractionEnabled = NO;
        [self.tabScroll insertSubview:pill atIndex:0];
    }

    x += 6; // trailing padding; "+ 新标签" is pinned outside the scroll area now (v1.10)

    self.tabScroll.contentSize = CGSizeMake(x, barH);
    if (selectedBtn) {
        [self.tabScroll scrollRectToVisible:CGRectInset(selectedBtn.frame, -24, 0) animated:NO];
    }
}

- (void)onTabTap:(UIButton *)sender {
    NSInteger target = sender.tag;
    if (target == self.tab || target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    // v3.1 (user's call): a selection tick the moment the top tab
    // actually switches, same frame as the lens starts gliding
    UISelectionFeedbackGenerator *feedback = [[UISelectionFeedbackGenerator alloc] init];
    [feedback prepare];
    [feedback selectionChanged];
    [self.view endEditing:YES];
    self.editingAll = NO;
    [self refreshNavEditButton];
    self.tab = target;
    [self saveLastTab];

    // flowing pill: glide the gray pill from the old tab to the new one
    // with a spring, and restyle the button labels in place (no rebuild,
    // so the pill view survives and can animate)
    UIView *pill = [self.tabScroll viewWithTag:9000];
    UIButton *targetBtn = nil;
    for (UIView *sub in self.tabScroll.subviews) {
        if (![sub isKindOfClass:[UIButton class]]) { continue; }
        UIButton *btn = (UIButton *)sub;
        if (btn.superview != self.tabScroll) { continue; }
        if (btn.tag == target && btn != sender && ![btn.titleLabel.text containsString:@"新标签"]) {
            // fallthrough: sender is the canonical target button
        }
        BOOL isTabBtn = (btn.tag >= 0 && btn.tag < (NSInteger)self.tabs.count &&
                         [btn.titleLabel.text isEqualToString:[self tabNameAtIndex:btn.tag]]);
        if (!isTabBtn) { continue; }
        BOOL selected = (btn.tag == target);
        btn.titleLabel.font = selected ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
                                       : [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        [btn setTitleColor:selected ? [UIColor labelColor] : [UIColor secondaryLabelColor]
                  forState:UIControlStateNormal];
        if (selected) { targetBtn = btn; }
    }
    if (pill && targetBtn) {
        // Interruptible system spring, starting from wherever the
        // lens currently is on screen if it was mid-flight.
        if (self.pillAnimator.isRunning) {
            CALayer *presentation = pill.layer.presentationLayer;
            if (presentation) pill.frame = presentation.frame;
            [self.pillAnimator stopAnimation:YES];
        }
        CGRect targetFrame = targetBtn.frame;
        if (UIAccessibilityIsReduceMotionEnabled()) {
            pill.frame = targetFrame;
            [self.tabScroll scrollRectToVisible:CGRectInset(targetFrame, -24, 0) animated:NO];
        } else {
            self.pillAnimator = [[UIViewPropertyAnimator alloc]
                initWithDuration:0.45 dampingRatio:0.85 animations:^{
                    pill.frame = targetFrame;
                    [self.tabScroll scrollRectToVisible:CGRectInset(targetFrame, -24, 0)
                                               animated:NO];
                }];
            [self.pillAnimator startAnimation];
        }
    } else {
        [self rebuildTabs];
    }

    // Content crossfades; no sideways slide.
    [self rebuildCardsWithCrossfade];
    [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.adjustedContentInset.top) animated:NO];
}

#pragma mark - Tab context menu (long press)

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    UIView *view = interaction.view;
    if (![view isKindOfClass:[UIButton class]]) {
        return nil;
    }
    if (view.superview != self.tabScroll) {
        // the menu button inside a card (edit mode): long-press menu for this record
        if (view.superview.superview == self.scrollView) {
            return [self cardMenuConfigurationForIndex:view.tag];
        }
        return nil;
    }
    NSInteger index = view.tag;
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return nil; }

    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggested) {
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];

        UIAction *rename = [UIAction actionWithTitle:@"重命名标签"
                                               image:[UIImage systemImageNamed:@"pencil"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self promptRenameTabAtIndex:index];
        }];
        [actions addObject:rename];

        UIAction *create = [UIAction actionWithTitle:@"新建标签"
                                               image:[UIImage systemImageNamed:@"plus.circle"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self onNewTab];
        }];
        [actions addObject:create];

        if (index > 0) {
            UIAction *left = [UIAction actionWithTitle:@"左移"
                                                 image:[UIImage systemImageNamed:@"arrow.left"]
                                            identifier:nil
                                               handler:^(__kindof UIAction * _Nonnull action) {
                [self moveTabAtIndex:index by:-1];
            }];
            [actions addObject:left];
        }
        if (index < (NSInteger)self.tabs.count - 1) {
            UIAction *right = [UIAction actionWithTitle:@"右移"
                                                  image:[UIImage systemImageNamed:@"arrow.right"]
                                             identifier:nil
                                                handler:^(__kindof UIAction * _Nonnull action) {
                [self moveTabAtIndex:index by:1];
            }];
            [actions addObject:right];
        }

        UIAction *delete = [UIAction actionWithTitle:@"删除标签"
                                               image:[UIImage systemImageNamed:@"trash"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self confirmDeleteTabAtIndex:index];
        }];
        delete.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:delete];

        return [UIMenu menuWithTitle:[self tabNameAtIndex:index] children:actions];
    }];
}

- (void)moveTabAtIndex:(NSInteger)index by:(NSInteger)delta {
    NSInteger target = index + delta;
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    if (target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    NSMutableDictionary *moving = self.tabs[index];
    [self.tabs removeObjectAtIndex:index];
    [self.tabs insertObject:moving atIndex:target];
    if (self.tab == index) {
        self.tab = target;
    } else if (self.tab == target) {
        self.tab = index;
    }
    [self saveTabs];
    [self saveLastTab];
    [self rebuildTabs];
}

- (void)promptRenameTabAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名标签"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.text = [self tabNameAtIndex:index];
        textField.placeholder = @"标签名";
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length > 0) {
            self.tabs[index][@"name"] = name;
            [self saveTabs];
            [self rebuildTabs];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// long press on the tab bar's blank area: same "new tab" entry as the tab menu
- (void)onTabBarLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) { return; }
    [self.view endEditing:YES];
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建标签" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self onNewTab];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onNewTab {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新建标签"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"标签名，比如：银行";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"创建" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) { name = @"未命名"; }
        [self.tabs addObject:[self makeTabWithName:name items:[NSMutableArray array]]];
        self.tab = (NSInteger)self.tabs.count - 1;
        [self saveTabs];
        [self saveLastTab];
        [self rebuildTabs];
        [self rebuildCards];
        [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.adjustedContentInset.top) animated:NO];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteTabAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    NSInteger count = (NSInteger)[self.tabs[index][@"items"] count];
    NSString *msg = count > 0
        ? [NSString stringWithFormat:@"这个标签里还有 %ld 条记录，删标签会一起删掉。", (long)count]
        : @"删了就找不回来了。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"删除标签「%@」？", [self tabNameAtIndex:index]]
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.tabs removeObjectAtIndex:index];
        if (self.tabs.count == 0) {
            [self.tabs addObject:[self makeTabWithName:@"常用" items:[NSMutableArray array]]];
        }
        if (self.tab >= (NSInteger)self.tabs.count) {
            self.tab = (NSInteger)self.tabs.count - 1;
        }
        [self saveTabs];
        [self saveLastTab];
        [self rebuildTabs];
        [self rebuildCards];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Card context menu (long press a copy button)


// v3.3: extra rows beyond account/password (backup email etc.).
// Stored inside the same item dict as extras: [{label, value}, ...]
// under the unchanged ipass_tabs_v1 key, so old data loads as-is
// (no extras key = no extra rows) and the label is user-editable.
- (NSMutableArray *)extrasOfItem:(NSMutableDictionary *)item {
    NSMutableArray *extras = item[@"extras"];
    if (![extras isKindOfClass:[NSMutableArray class]]) {
        extras = extras ? [extras mutableCopy] : [NSMutableArray array];
        item[@"extras"] = extras;
    }
    for (NSInteger i = 0; i < (NSInteger)extras.count; i++) {
        if (![extras[i] isKindOfClass:[NSMutableDictionary class]]) {
            extras[i] = [extras[i] mutableCopy];
        }
    }
    return extras;
}

- (CGFloat)cardHeightForItem:(NSMutableDictionary *)item {
    return kCardHeight + (CGFloat)[self extrasOfItem:item].count * kRowHeight;
}

- (void)addExtraRowAtIndex:(NSInteger)index {
    [self.view endEditing:YES];
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    NSMutableArray *extras = [self extrasOfItem:items[index]];
    NSString *label = extras.count == 0 ? @"备用邮箱" : @"备注";
    [extras addObject:[@{@"label": label, @"value": @""} mutableCopy]];
    [self saveTabs];
    // land in edit mode with the new row's value field focused,
    // ready to type; tap its name on the left to rename it
    self.editingAll = YES;
    [self refreshNavEditButton];
    [self rebuildCards];
    NSInteger extraIndex = (NSInteger)extras.count - 1;
    for (UIView *card in self.cardViews) {
        if (card.tag != index) { continue; }
        CGRect visible = CGRectInset(card.frame, 0, -40);
        [self.scrollView scrollRectToVisible:visible animated:YES];
        UITextField *field = [self fieldWithTag:300000 + index * 1000 + extraIndex inView:card];
        [field becomeFirstResponder];
        break;
    }
}

- (void)deleteLastExtraRowAtIndex:(NSInteger)index {
    [self.view endEditing:YES];
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    NSMutableArray *extras = [self extrasOfItem:items[index]];
    if (extras.count == 0) { return; }
    NSString *value = extras.lastObject[@"value"] ?: @"";
    if (value.length == 0) {
        [extras removeLastObject];
        [self saveTabs];
        [self rebuildCardsWithCrossfade];
        return;
    }
    NSString *label = extras.lastObject[@"label"] ?: @"这一栏";
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:[NSString stringWithFormat:@"删除「%@」这一栏？", label]
                         message:@"这一栏填的内容会一起删掉。"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *tabItems = [self currentItems];
        if (index < (NSInteger)tabItems.count) {
            NSMutableArray *ex = [self extrasOfItem:tabItems[index]];
            if (ex.count > 0) { [ex removeLastObject]; }
            [self saveTabs];
            [self rebuildCardsWithCrossfade];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (UIMenu *)cardMenuForIndex:(NSInteger)index {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return nil; }

    NSMutableArray<UIAction *> *actions = [NSMutableArray array];
    UIAction *addRow = [UIAction actionWithTitle:@"增加一栏"
                                           image:[UIImage systemImageNamed:@"plus"]
                                      identifier:nil
                                         handler:^(__kindof UIAction * _Nonnull action) {
        [self addExtraRowAtIndex:index];
    }];
    [actions addObject:addRow];
    if ([self extrasOfItem:items[index]].count > 0) {
        UIAction *delRow = [UIAction actionWithTitle:@"删除最后一栏"
                                               image:[UIImage systemImageNamed:@"minus.circle"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self deleteLastExtraRowAtIndex:index];
        }];
        [actions addObject:delRow];
    }
    for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
        if (i == self.tab) { continue; }
        NSInteger target = i;
        UIAction *move = [UIAction actionWithTitle:[NSString stringWithFormat:@"移到「%@」", [self tabNameAtIndex:i]]
                                             image:[UIImage systemImageNamed:@"folder"]
                                        identifier:nil
                                           handler:^(__kindof UIAction * _Nonnull action) {
            [self moveItemAtIndex:index toTab:target];
        }];
        [actions addObject:move];
    }
    UIAction *moveNew = [UIAction actionWithTitle:@"移到新标签…"
                                            image:[UIImage systemImageNamed:@"folder.badge.plus"]
                                       identifier:nil
                                          handler:^(__kindof UIAction * _Nonnull action) {
        [self promptMoveItemAtIndex:index toNewTab:YES];
    }];
    [actions addObject:moveNew];

    NSInteger count = (NSInteger)items.count;
    if (index > 0) {
        UIAction *up = [UIAction actionWithTitle:@"上移"
                                           image:[UIImage systemImageNamed:@"chevron.up"]
                                      identifier:nil
                                         handler:^(__kindof UIAction * _Nonnull action) {
            [self reorderItemAtIndex:index toIndex:index - 1];
        }];
        [actions addObject:up];
    }
    if (index < count - 1) {
        UIAction *down = [UIAction actionWithTitle:@"下移"
                                             image:[UIImage systemImageNamed:@"chevron.down"]
                                        identifier:nil
                                           handler:^(__kindof UIAction * _Nonnull action) {
            [self reorderItemAtIndex:index toIndex:index + 1];
        }];
        [actions addObject:down];
    }
    if (index > 1) {
        UIAction *top = [UIAction actionWithTitle:@"置顶"
                                            image:[UIImage systemImageNamed:@"arrow.up.to.line"]
                                       identifier:nil
                                          handler:^(__kindof UIAction * _Nonnull action) {
            [self reorderItemAtIndex:index toIndex:0];
        }];
        [actions addObject:top];
    }
    if (index < count - 2) {
        UIAction *bottom = [UIAction actionWithTitle:@"置底"
                                               image:[UIImage systemImageNamed:@"arrow.down.to.line"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self reorderItemAtIndex:index toIndex:(NSInteger)[self currentItems].count - 1];
        }];
        [actions addObject:bottom];
    }

    UIAction *delete = [UIAction actionWithTitle:@"删除这条记录"
                                           image:[UIImage systemImageNamed:@"trash"]
                                      identifier:nil
                                         handler:^(__kindof UIAction * _Nonnull action) {
        [self confirmDeleteItemAtIndex:index];
    }];
    delete.attributes = UIMenuElementAttributesDestructive;
    [actions addObject:delete];

    return [UIMenu menuWithTitle:@"这条记录" children:actions];
}

- (UIContextMenuConfiguration *)cardMenuConfigurationForIndex:(NSInteger)index {
    if (![self cardMenuForIndex:index]) { return nil; }
    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggested) {
        return [self cardMenuForIndex:index];
    }];
}


- (NSMutableArray *)itemsOfTabAtIndex:(NSInteger)index {
    NSMutableArray *items = self.tabs[index][@"items"];
    if (![items isKindOfClass:[NSMutableArray class]]) {
        items = [items mutableCopy];
        self.tabs[index][@"items"] = items;
    }
    return items;
}

- (void)moveItemAtIndex:(NSInteger)index toTab:(NSInteger)target {
    if (target == self.tab || target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    [self.view endEditing:YES];
    NSMutableArray *src = [self currentItems];
    if (index < 0 || index >= (NSInteger)src.count) { return; }
    NSMutableDictionary *item = src[index];
    [src removeObjectAtIndex:index];
    [[self itemsOfTabAtIndex:target] addObject:item];
    [self saveTabs];
    [self rebuildCardsWithCrossfade];
}

- (void)reorderItemAtIndex:(NSInteger)index toIndex:(NSInteger)target {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    if (target < 0 || target >= (NSInteger)items.count || target == index) { return; }
    [self.view endEditing:YES];
    NSMutableDictionary *item = items[index];
    [items removeObjectAtIndex:index];
    [items insertObject:item atIndex:target];
    [self saveTabs];
    [self rebuildCardsWithCrossfade];
}

- (void)promptMoveItemAtIndex:(NSInteger)index toNewTab:(BOOL)toNewTab {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"移到新标签"
                                                                   message:@"给新标签起个名字，这条记录会移过去。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"标签名，比如：银行";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"创建并移过去" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) { name = @"未命名"; }
        [self.tabs addObject:[self makeTabWithName:name items:[NSMutableArray array]]];
        NSInteger target = (NSInteger)self.tabs.count - 1;
        NSMutableArray *src = [self currentItems];
        if (index < (NSInteger)src.count) {
            NSMutableDictionary *item = src[index];
            [src removeObjectAtIndex:index];
            [[self itemsOfTabAtIndex:target] addObject:item];
        }
        [self saveTabs];
        [self rebuildTabs];
        [self rebuildCards];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteItemAtIndex:(NSInteger)index {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除这条记录？"
                                                                   message:@"删了就找不回来了。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *tabItems = [self currentItems];
        if (index < (NSInteger)tabItems.count) {
            [tabItems removeObjectAtIndex:index];
            [self saveTabs];
            [self rebuildCardsWithCrossfade];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Cards

- (void)rebuildCards {
    for (UIView *sub in [self.scrollView.subviews copy]) {
        [sub removeFromSuperview];
    }
    self.cardViews = [NSMutableArray array];
    CGFloat w = self.view.bounds.size.width;
    if (w <= 0) { return; }
    CGFloat cardW = w - 32;
    CGFloat y = 16;

    if (self.tab > (NSInteger)self.tabs.count - 1) { self.tab = (NSInteger)self.tabs.count - 1; }
    if (self.tab < 0) { self.tab = 0; }
    NSMutableArray *items = [self currentItems];

    // v2.0: while searching, cards keep their real item index in their tags
    // (copy / edit / menus all key off it) but only matches are laid out
    BOOL searching = self.searchText.length > 0;
    NSMutableArray<NSNumber *> *visible = [NSMutableArray array];
    for (NSInteger i = 0; i < (NSInteger)items.count; i++) {
        if (!searching) { [visible addObject:@(i)]; continue; }
        NSString *acc = items[i][@"account"] ?: @"";
        NSString *nm = items[i][@"name"] ?: @"";
        BOOL hit = [acc rangeOfString:self.searchText options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [nm rangeOfString:self.searchText options:NSCaseInsensitiveSearch].location != NSNotFound;
        if (!hit) {
            for (NSDictionary *extra in [self extrasOfItem:items[i]]) {
                NSString *el = extra[@"label"] ?: @"";
                NSString *ev = extra[@"value"] ?: @"";
                if ([el rangeOfString:self.searchText options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [ev rangeOfString:self.searchText options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    hit = YES;
                    break;
                }
            }
        }
        if (hit) { [visible addObject:@(i)]; }
    }

    if (visible.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(16, 64, cardW, 70)];
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = [UIColor secondaryLabelColor];
        empty.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        empty.text = searching ? @"没有找到匹配的账号" : @"这个标签还没有记录\n点下方 ＋ 添加";
        [self.scrollView addSubview:empty];
        y = 150;
    } else {
        for (NSNumber *n in visible) {
            UIView *card = [self cardForIndex:n.integerValue width:cardW];
            CGFloat cardH = [self cardHeightForItem:items[n.integerValue]];
            card.frame = CGRectMake(16, y, cardW, cardH);
            [self.scrollView addSubview:card];
            [self.cardViews addObject:card];
            y += cardH + 14;
        }
        y += 2;
    }

    // No in-list add button: the glass plus is fixed at the screen's
    // bottom-right; the extra tail room lets the last card scroll
    // clear of its 54pt circle.
    self.scrollView.contentSize = CGSizeMake(w, y + 92);
    [self saveLastTab];
}

// one labelled input row (v2.0: flat on the card, hairline-separated like
// Apple's own grouped lists — no more gray box), with a small label and a
// text field, plus (for the password row) an eye toggle at the right edge
- (UIView *)rowAtY:(CGFloat)rowY width:(CGFloat)rowW label:(NSString *)label
             value:(NSString *)value placeholder:(NSString *)placeholder
               tag:(NSInteger)tag secure:(BOOL)secure index:(NSInteger)index {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, rowY, rowW, kRowHeight)];

    UILabel *lab = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, 38, kRowHeight)];
    lab.text = label;
    lab.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    lab.textColor = [UIColor secondaryLabelColor];
    [box addSubview:lab];

    // v2.3: both rows reserve the same 58pt on the right — the account row
    // for the card's edit button, the password row for the eye toggle
    CGFloat fieldW = rowW - 54 - 58;
    UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(54, 0, fieldW, kRowHeight)];
    if (secure) {
        // passwords read best in the system monospaced face, sized with the system
        if (@available(iOS 13.0, *)) {
            field.font = [UIFont monospacedSystemFontOfSize:16 weight:UIFontWeightRegular];
        } else {
            field.font = [UIFont fontWithName:@"Menlo" size:15] ?: [UIFont systemFontOfSize:15];
        }
    } else {
        field.font = [UIFont systemFontOfSize:16];
    }
    field.text = value;
    field.placeholder = placeholder;
    field.tag = tag;
    field.delegate = self;
    field.returnKeyType = UIReturnKeyDone;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    field.secureTextEntry = secure;
    if (secure) {
        // opt this field out of iOS credential AutoFill: without this, iOS
        // treats the account+password pair as a login and pops up its own
        // Passwords app "save password?" prompt after every edit (v1.7 fix)
        field.textContentType = UITextContentTypeOneTimeCode;
    }
    [box addSubview:field];

    if (secure) {
        UIButton *eye = [UIButton buttonWithType:UIButtonTypeSystem];
        eye.frame = CGRectMake(rowW - 14 - 40, 0, 40, kRowHeight);
        [eye setImage:[UIImage systemImageNamed:@"eye.slash"] forState:UIControlStateNormal];
        eye.tintColor = [UIColor secondaryLabelColor];
        eye.tag = index;
        eye.accessibilityLabel = @"显示或隐藏密码";
        [eye addTarget:self action:@selector(onToggleEye:) forControlEvents:UIControlEventTouchUpInside];
        [box addSubview:eye];
    }
    return box;
}

- (UIImage *)symbolImageNamed:(NSString *)name pointSize:(CGFloat)pointSize {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pointSize
                                                                                        weight:UIImageSymbolWeightSemibold];
    return [[UIImage systemImageNamed:name] imageByApplyingSymbolConfiguration:cfg];
}


// one extra row: editable name on the left (user's call -- rename
// 备用邮箱 to anything), value on the right; tap value copies
// outside edit mode, same as the account row
- (UIView *)extraRowAtY:(CGFloat)rowY width:(CGFloat)rowW
                  label:(NSString *)label value:(NSString *)value
                  index:(NSInteger)index extraIndex:(NSInteger)extraIndex {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(0, rowY, rowW, kRowHeight)];
    UITextField *lab = [[UITextField alloc] initWithFrame:CGRectMake(14, 0, 64, kRowHeight)];
    lab.text = label;
    lab.placeholder = @"名称";
    lab.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    lab.textColor = [UIColor secondaryLabelColor];
    lab.tag = 400000 + index * 1000 + extraIndex;
    lab.delegate = self;
    lab.returnKeyType = UIReturnKeyDone;
    lab.autocapitalizationType = UITextAutocapitalizationTypeNone;
    lab.autocorrectionType = UITextAutocorrectionTypeNo;
    [box addSubview:lab];

    UITextField *field = [[UITextField alloc]
        initWithFrame:CGRectMake(82, 0, rowW - 82 - 58, kRowHeight)];
    field.font = [UIFont systemFontOfSize:16];
    field.text = value;
    field.placeholder = @"输入内容";
    field.tag = 300000 + index * 1000 + extraIndex;
    field.delegate = self;
    field.returnKeyType = UIReturnKeyDone;
    field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    field.autocorrectionType = UITextAutocorrectionTypeNo;
    [box addSubview:field];
    return box;
}

- (UIButton *)cardMenuButtonAtY:(CGFloat)rowY cardW:(CGFloat)cardW index:(NSInteger)index {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    // Shown only in edit mode, at the account row's right edge, as a
    // small glass circle; the system menu grows out of the button.
    btn.frame = CGRectMake(cardW - 14 - 38, rowY + (kRowHeight - 38) / 2.0, 38, 38);
    UIVisualEffectView *glass = IPMakeGlassView(19);
    glass.frame = btn.bounds;
    glass.userInteractionEnabled = NO;
    glass.autoresizingMask =
        UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [btn insertSubview:glass atIndex:0];
    // v3.2 root fix (user's screenshot): a UIButton's own imageView
    // sits UNDER the inserted glass view, so the glass frosted the
    // dots pale gray no matter the tint/size. Same structure as the
    // ＋ button, whose plus is black and clear: dots as a separate
    // image view ABOVE the glass, 20pt bold, full label colour
    // (black in light mode like the text beside it, white in dark)
    UIImageSymbolConfiguration *cfg =
        [UIImageSymbolConfiguration configurationWithPointSize:20
                                                        weight:UIImageSymbolWeightBold];
    UIImage *dots = [[UIImage systemImageNamed:@"ellipsis"]
        imageByApplyingSymbolConfiguration:cfg];
    UIImageView *dotsIcon = [[UIImageView alloc] initWithImage:dots];
    dotsIcon.tintColor = [UIColor labelColor];
    dotsIcon.userInteractionEnabled = NO;
    [dotsIcon sizeToFit];
    dotsIcon.center = CGPointMake(19, 19);
    [btn addSubview:dotsIcon];
    btn.tintColor = [UIColor labelColor];
    btn.backgroundColor = [UIColor clearColor];
    btn.layer.cornerRadius = 19;
    btn.layer.cornerCurve = kCACornerCurveContinuous;
    btn.tag = index;
    btn.accessibilityLabel = @"这条记录的菜单";
    // v2.6: the record menu hangs off the button itself — a tap pops it
    // right out of the ••• (user's call; the v2.5 bottom action sheet
    // felt detached from the button it belongs to)
    btn.menu = [self cardMenuForIndex:index];
    btn.showsMenuAsPrimaryAction = YES;
    return btn;
}

- (UITextField *)fieldWithTag:(NSInteger)tag inView:(UIView *)view {
    if ([view isKindOfClass:[UITextField class]] && view.tag == tag) {
        return (UITextField *)view;
    }
    for (UIView *sub in view.subviews) {
        UITextField *found = [self fieldWithTag:tag inView:sub];
        if (found) { return found; }
    }
    return nil;
}

- (void)refreshNavEditButton {
    BOOL editing = self.editingAll;
    // Plain image swap on the bar item; the system animates the
    // glass circle around it on iOS 26.
    self.editBarItem.image =
        [self symbolImageNamed:(editing ? @"checkmark" : @"square.and.pencil")
                     pointSize:17];
    self.editBarItem.accessibilityLabel = editing ? @"完成" : @"编辑";
}

- (void)onEditToggle {
    if (self.editingAll) {
        // done: endEditing saves through textFieldDidEndEditing, then the
        // rebuild restores the read-only cards (password dots included)
        self.editingAll = NO;
        [self.view endEditing:YES];
        [self refreshNavEditButton];
        [self rebuildCardsWithCrossfade];
        return;
    }
    self.editingAll = YES;
    [self refreshNavEditButton];
    [self rebuildCardsWithCrossfade];
}

- (UIView *)cardForIndex:(NSInteger)index width:(CGFloat)cardW {
    NSMutableDictionary *item = [self currentItems][index];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardW, [self cardHeightForItem:item])];
    // Content layer: opaque system background, no glass.
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.05;
    card.layer.shadowRadius = 8;
    card.layer.shadowOffset = CGSizeMake(0, 2);

    // v2.0: full-width flat rows with a hairline between them
    UIView *accountRow = [self rowAtY:8 width:cardW label:@"账号" value:item[@"account"]
                          placeholder:@"输入账号" tag:10000 + index secure:NO index:index];
    [card addSubview:accountRow];
    if (self.editingAll) {
        [card addSubview:[self cardMenuButtonAtY:8 cardW:cardW index:index]];
    }

    UIView *hairline = [[UIView alloc] initWithFrame:CGRectMake(14, 8 + kRowHeight, cardW - 28, 0.5)];
    hairline.backgroundColor = [UIColor separatorColor];
    [card addSubview:hairline];

    UIView *passwordRow = [self rowAtY:8 + kRowHeight width:cardW label:@"密码" value:item[@"password"]
                           placeholder:@"输入密码" tag:20000 + index secure:YES index:index];
    [card addSubview:passwordRow];

    NSMutableArray *extras = [self extrasOfItem:item];
    for (NSInteger j = 0; j < (NSInteger)extras.count; j++) {
        CGFloat rowY = 8 + kRowHeight * (2 + j);
        UIView *line = [[UIView alloc] initWithFrame:CGRectMake(14, rowY, cardW - 28, 0.5)];
        line.backgroundColor = [UIColor separatorColor];
        [card addSubview:line];
        UIView *extraRow = [self extraRowAtY:rowY width:cardW
                                       label:extras[j][@"label"] value:extras[j][@"value"]
                                       index:index extraIndex:j];
        [card addSubview:extraRow];
    }

    card.tag = index;
    // long-press-and-drag on the card reorders it (same as the FFmpeg app);
    // the long-press menu (delete / move) lives on the edit-mode ••• button,
    // because a card-wide context menu would fight the drag gesture
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                       action:@selector(onCardLongPress:)];
    drag.minimumPressDuration = 0.3;
    drag.allowableMovement = 10000;
    drag.delegate = self;
    [card addGestureRecognizer:drag];

    return card;
}

#pragma mark - Drag to reorder

- (CGFloat)slotYForIndex:(NSInteger)index {
    CGFloat y = 16.0;
    NSMutableArray *items = [self currentItems];
    for (NSInteger i = 0; i < index && i < (NSInteger)items.count; i++) {
        y += [self cardHeightForItem:items[i]] + 14.0;
    }
    return y;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (![gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) { return YES; }
    UIView *v = touch.view;
    while (v && v != gestureRecognizer.view) {
        if ([v isKindOfClass:[UIButton class]]) { return NO; }
        if (([v isKindOfClass:[UITextField class]] || [v isKindOfClass:[UITextView class]]) && v.isFirstResponder) {
            return NO; // currently editing this text: long press keeps its text behaviour
        }
        v = v.superview;
    }
    return YES;
}

- (void)onCardLongPress:(UILongPressGestureRecognizer *)gesture {
    UIView *card = gesture.view;
    if (!card) { return; }

    if (gesture.state == UIGestureRecognizerStateBegan) {
        // no reordering while a search filter is active (positions are filtered)
        if ([self currentItems].count < 2 || self.draggingCard || self.searchText.length > 0) { return; }
        [self.view endEditing:YES];
        self.draggingCard = card;
        self.draggingIndex = card.tag;
        CGPoint inScroll = [gesture locationInView:self.scrollView];
        self.dragGrabOffsetY = inScroll.y - card.frame.origin.y;
        self.dragTouchInView = [gesture locationInView:self.view];
        self.scrollView.scrollEnabled = NO;
        [self.scrollView bringSubviewToFront:card];
        [self springAnimateWithDuration:0.25 animations:^{
            card.transform = CGAffineTransformMakeScale(1.03, 1.03);
            card.layer.shadowOpacity = 0.18;
            card.layer.shadowRadius = 14;
            card.layer.shadowOffset = CGSizeMake(0, 6);
        } completion:nil];
        self.dragScrollTimer = [NSTimer scheduledTimerWithTimeInterval:0.016
                                                                target:self
                                                              selector:@selector(onDragScrollTick)
                                                              userInfo:nil
                                                               repeats:YES];
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        if (self.draggingCard != card) { return; }
        self.dragTouchInView = [gesture locationInView:self.view];
        [self updateDragPosition];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        if (self.draggingCard != card) { return; }
        [self.dragScrollTimer invalidate];
        self.dragScrollTimer = nil;
        self.scrollView.scrollEnabled = YES;
        UIView *dragged = self.draggingCard;
        NSInteger finalIndex = self.draggingIndex;
        self.draggingCard = nil;
        [self springAnimateWithDuration:0.35 animations:^{
            CGRect f = dragged.frame;
            f.origin.y = [self slotYForIndex:finalIndex];
            dragged.frame = f;
            dragged.transform = CGAffineTransformIdentity;
            dragged.layer.shadowOpacity = 0.05;
            dragged.layer.shadowRadius = 8;
            dragged.layer.shadowOffset = CGSizeMake(0, 2);
        } completion:^(BOOL finished) {
            [self saveTabs];
            [self rebuildCards];
        }];
    }
}

- (void)updateDragPosition {
    UIView *card = self.draggingCard;
    if (!card) { return; }
    NSInteger count = (NSInteger)[self currentItems].count;
    if (count < 2) { return; }
    CGPoint inScroll = [self.scrollView convertPoint:self.dragTouchInView fromView:self.view];
    CGFloat newY = inScroll.y - self.dragGrabOffsetY;
    newY = MAX([self slotYForIndex:0], MIN(newY, [self slotYForIndex:count - 1]));
    CGRect f = card.frame;
    f.origin.y = newY;
    card.frame = f;

    NSInteger target = 0;
    CGFloat best = CGFLOAT_MAX;
    for (NSInteger i = 0; i < count; i++) {
        CGFloat d = fabs([self slotYForIndex:i] - newY);
        if (d < best) { best = d; target = i; }
    }
    if (target == self.draggingIndex) { return; }

    NSMutableArray *items = [self currentItems];
    NSMutableDictionary *item = items[self.draggingIndex];
    [items removeObjectAtIndex:self.draggingIndex];
    [items insertObject:item atIndex:target];
    UIView *movedView = self.cardViews[self.draggingIndex];
    [self.cardViews removeObjectAtIndex:self.draggingIndex];
    [self.cardViews insertObject:movedView atIndex:target];
    self.draggingIndex = target;
    card.tag = target;

    [self springAnimateWithDuration:0.35 animations:^{
        for (NSInteger p = 0; p < (NSInteger)self.cardViews.count; p++) {
            UIView *sibling = self.cardViews[p];
            sibling.tag = p;
            if (sibling == card) { continue; }
            CGRect sf = sibling.frame;
            sf.origin.y = [self slotYForIndex:p];
            sibling.frame = sf;
        }
    } completion:nil];
}

- (void)onDragScrollTick {
    if (!self.draggingCard) { return; }
    CGFloat localY = self.dragTouchInView.y - self.scrollView.frame.origin.y;
    CGFloat h = self.scrollView.bounds.size.height;
    CGFloat dy = 0;
    if (localY < 100) { dy = -9; }
    else if (localY > h - 100) { dy = 9; }
    if (dy == 0) { return; }
    CGFloat minOffset = -self.scrollView.adjustedContentInset.top;
    CGFloat maxOffset = MAX(minOffset, self.scrollView.contentSize.height + self.scrollView.adjustedContentInset.bottom - h);
    CGFloat newOffset = MAX(minOffset, MIN(self.scrollView.contentOffset.y + dy, maxOffset));
    if (fabs(newOffset - self.scrollView.contentOffset.y) < 0.5) { return; }
    self.scrollView.contentOffset = CGPointMake(0, newOffset);
    [self updateDragPosition];
}

#pragma mark - Actions

- (void)onAdd {
    [self.view endEditing:YES];
    // a new record would be invisible under an active search filter; clear it
    if (self.searchText.length > 0) {
        self.searchText = @"";
        self.searchField.text = @"";
    }
    NSMutableArray *items = [self currentItems];
    [items addObject:[@{@"name": @"", @"account": @"", @"password": @""} mutableCopy]];
    [self saveTabs];
    // v2.4: adding switches the list into edit mode and lands on the new
    // record's account field, ready to type
    NSInteger newIndex = (NSInteger)items.count - 1;
    self.editingAll = YES;
    [self refreshNavEditButton];
    [self rebuildCards];
    UIEdgeInsets adj = self.scrollView.adjustedContentInset;
    CGFloat maxY = MAX(-adj.top, self.scrollView.contentSize.height + adj.bottom - self.scrollView.bounds.size.height);
    [self.scrollView setContentOffset:CGPointMake(0, maxY) animated:YES];
    for (UIView *card in self.cardViews) {
        if (card.tag != newIndex) { continue; }
        if (!UIAccessibilityIsReduceMotionEnabled()) {
            card.alpha = 0;
            card.transform = CGAffineTransformMakeScale(0.96, 0.96);
            [self springAnimateWithDuration:0.4 animations:^{
                card.alpha = 1;
                card.transform = CGAffineTransformIdentity;
            } completion:nil];
        }
        UITextField *account = [self fieldWithTag:10000 + newIndex inView:card];
        [account becomeFirstResponder];
        break;
    }
}

- (void)onDelete:(UIButton *)sender {
    NSInteger index = sender.tag;
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除这条记录？"
                                                                   message:@"删了就找不回来了。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *tabItems = [self currentItems];
        if (index < (NSInteger)tabItems.count) {
            [tabItems removeObjectAtIndex:index];
            [self saveTabs];
            [self rebuildCardsWithCrossfade];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)flashCopiedField:(UITextField *)field value:(NSString *)value {
    [self.view endEditing:YES];
    [UIPasteboard generalPasteboard].string = value ?: @"";

    // Feedback without a copy button: a success haptic and a
    // monochrome check with the system symbol bounce, in the gap
    // before the row's right-side control; gone again after ~1.1s.
    // The value text itself does not change colour.
    UINotificationFeedbackGenerator *feedback = [[UINotificationFeedbackGenerator alloc] init];
    [feedback notificationOccurred:UINotificationFeedbackTypeSuccess];
    UIView *row = field.superview;
    if (!row) { return; }
    UIImageView *check = [[UIImageView alloc] initWithImage:[self symbolImageNamed:@"checkmark" pointSize:14]];
    check.tintColor = [UIColor labelColor];
    check.frame = CGRectMake(row.bounds.size.width - 82, (kRowHeight - 20) / 2.0, 20, 20);
    check.alpha = 0;
    [row addSubview:check];
    [UIView animateWithDuration:0.15
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ check.alpha = 1; }
                     completion:nil];
    IPAddSymbolBounce(check);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.25 animations:^{
            check.alpha = 0;
        } completion:^(BOOL finished) {
            [check removeFromSuperview];
        }];
    });
}

- (void)onToggleEye:(UIButton *)sender {
    UIView *box = sender.superview;
    for (UIView *sub in box.subviews) {
        if ([sub isKindOfClass:[UITextField class]]) {
            UITextField *field = (UITextField *)sub;
            BOOL wasFirstResponder = field.isFirstResponder;
            field.secureTextEntry = !field.secureTextEntry;
            // toggling secure entry can drop the text on some iOS versions; restore it
            NSString *text = field.text;
            field.text = @"";
            field.text = text;
            if (wasFirstResponder) { [field becomeFirstResponder]; }
            NSString *img = field.secureTextEntry ? @"eye.slash" : @"eye";
            [sender setImage:[UIImage systemImageNamed:img] forState:UIControlStateNormal];
            IPAddSymbolBounce(sender.imageView);
            break;
        }
    }
}

#pragma mark - Keyboard avoidance

- (UIView *)firstResponderInView:(UIView *)view {
    if (view.isFirstResponder) { return view; }
    for (UIView *sub in view.subviews) {
        UIView *found = [self firstResponderInView:sub];
        if (found) { return found; }
    }
    return nil;
}

- (void)keyboardWillShow:(NSNotification *)note {
    self.keyboardUp = YES;
    CGRect kbFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve =
        [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    UIEdgeInsets insets = self.scrollView.contentInset;
    insets.bottom = kbFrame.size.height + 10;
    [UIView animateWithDuration:duration
                          delay:0
                        options:(UIViewAnimationOptions)(curve << 16) |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    } completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *responder = [self firstResponderInView:self.view];
        UIView *card = responder;
        while (card && card.superview != self.scrollView) {
            card = card.superview;
        }
        if (card) {
            CGRect target = CGRectInset(card.frame, 0, -10);
            target.size.height += 14;
            [self.scrollView scrollRectToVisible:target animated:YES];
        }
    });
}

- (void)keyboardWillHide:(NSNotification *)note {
    self.keyboardUp = NO;
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationCurve curve =
        [note.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue];
    [UIView animateWithDuration:duration
                          delay:0
                        options:(UIViewAnimationOptions)(curve << 16) |
                                UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        UIEdgeInsets insets = self.scrollView.contentInset;
        insets.bottom = self.bottomInsetBase > 0 ? self.bottomInsetBase : 18.0;
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    } completion:nil];
}

#pragma mark - Text delegates

- (BOOL)textFieldShouldBeginEditing:(UITextField *)textField {
    if (textField == self.searchField) { return YES; }
    NSInteger tag = textField.tag;
    if (tag < 10000) { return YES; }
    if (self.editingAll) { return YES; }
    // v2.5: outside edit mode, the tap that would have focused the field
    // copies its value instead and the keyboard stays down. (v2.3/v2.4 did
    // this with a tap gesture recognizer ON the field — on the real device
    // that recognizer swallowed the touch and the field could never take
    // focus even in edit mode, so the recognizers are gone.)
    NSMutableArray *items = [self currentItems];
    if (tag >= 400000) { return NO; } // extra-row name: edit mode only
    if (tag >= 300000) {
        NSInteger index = (tag - 300000) / 1000;
        NSInteger extraIndex = (tag - 300000) % 1000;
        if (index >= 0 && index < (NSInteger)items.count) {
            NSMutableArray *extras = [self extrasOfItem:items[index]];
            if (extraIndex < (NSInteger)extras.count) {
                [self flashCopiedField:textField value:extras[extraIndex][@"value"]];
            }
        }
        return NO;
    }
    NSInteger index = (tag >= 20000) ? tag - 20000 : tag - 10000;
    if (index >= 0 && index < (NSInteger)items.count) {
        [self flashCopiedField:textField value:items[index][(tag >= 20000) ? @"password" : @"account"]];
    }
    return NO;
}

- (void)setEyeIcon:(NSString *)name forPasswordField:(UITextField *)field {
    for (UIView *sub in field.superview.subviews) {
        if ([sub isKindOfClass:[UIButton class]]) {
            UIButton *eye = (UIButton *)sub;
            [eye setImage:[UIImage systemImageNamed:name] forState:UIControlStateNormal];
            IPAddSymbolBounce(eye.imageView);
        }
    }
}

- (void)textFieldDidBeginEditing:(UITextField *)textField {
    if (textField.tag < 20000 || textField.tag >= 30000) { return; }
    // v2.4: a password being edited shows itself; it hides again when done
    if (textField.secureTextEntry) {
        textField.secureTextEntry = NO;
        [self setEyeIcon:@"eye" forPasswordField:textField];
    }
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    if (textField == self.searchField) { return; }
    NSInteger tag = textField.tag;
    NSMutableArray *items = [self currentItems];
    if (tag >= 300000) {
        BOOL isLabel = tag >= 400000;
        NSInteger base = isLabel ? 400000 : 300000;
        NSInteger index = (tag - base) / 1000;
        NSInteger extraIndex = (tag - base) % 1000;
        if (index >= 0 && index < (NSInteger)items.count) {
            NSMutableArray *extras = [self extrasOfItem:items[index]];
            if (extraIndex < (NSInteger)extras.count) {
                extras[extraIndex][isLabel ? @"label" : @"value"] = textField.text ?: @"";
                [self saveTabs];
            }
        }
        return;
    }
    NSString *key = @"name";
    NSInteger index = tag;
    if (tag >= 20000) {
        key = @"password";
        index = tag - 20000;
    } else if (tag >= 10000) {
        key = @"account";
        index = tag - 10000;
    }
    if (index >= 0 && index < (NSInteger)items.count) {
        items[index][key] = textField.text ?: @"";
        [self saveTabs];
    }
    if (tag >= 20000 && tag < 30000 && !textField.secureTextEntry) {
        // v2.4: the password hides itself again once editing it is over
        textField.secureTextEntry = YES;
        [self setEyeIcon:@"eye.slash" forPasswordField:textField];
    }
}

@end
