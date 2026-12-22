#import "AppDelegate.h"
#import "RootViewController.h"

// v3.8 diagnostic: v3.4-v3.7 crash on launch on device while v2.6
// opens; breadcrumbs + exception log go to Documents/ipass-diag.txt
// (readable in Files) to locate the crash stage.
static void IPDiag(NSString *stage) {
    NSString *dir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *path = [dir stringByAppendingPathComponent:@"ipass-diag.txt"];
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], stage];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!fh) { [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]; return; }
    [fh seekToEndOfFile]; [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [fh closeFile];
}
static void IPExceptionHandler(NSException *e) {
    IPDiag([NSString stringWithFormat:@"EXCEPTION %@ %@\n%@", e.name, e.reason,
            [e.callStackSymbols componentsJoinedByString:@"\n"]]);
}

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    NSSetUncaughtExceptionHandler(IPExceptionHandler);
    IPDiag([NSString stringWithFormat:@"launch iOS %@", [UIDevice currentDevice].systemVersion]);
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    RootViewController *root = [[RootViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    self.window.rootViewController = nav;
    self.window.backgroundColor = [UIColor systemBackgroundColor];
    [self.window makeKeyAndVisible];
    IPDiag(@"window key");
    return YES;
}

@end
