#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <signal.h>

static const NSTimeInterval idleLimit = 120;

// IOHIDSystem exposes elapsed time, without observing individual input events.
static NSNumber *idleSeconds(void) {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                       IOServiceMatching("IOHIDSystem"));
    if (!service) return nil;
    id value = CFBridgingRelease(IORegistryEntryCreateCFProperty(
        service, CFSTR("HIDIdleTime"), kCFAllocatorDefault, 0));
    IOObjectRelease(service);
    if (![value isKindOfClass:NSNumber.class]) return nil;
    return @([value doubleValue] / 1e9);
}

static BOOL desktopAttended(NSNumber *idle) {
    NSDictionary *session = CFBridgingRelease(CGSessionCopyCurrentDictionary());
    return idle && idle.doubleValue < idleLimit &&
           [session[(__bridge NSString *)kCGSessionOnConsoleKey] boolValue] &&
           ![session[@"CGSSessionScreenIsLocked"] boolValue] &&
           !CGDisplayIsAsleep(CGMainDisplayID());
}

static BOOL runCommand(NSString *executable, NSArray<NSString *> *arguments) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:executable];
    task.arguments = arguments;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) {
        NSLog(@"Unable to launch %@: %@", executable, error.localizedDescription);
        return NO;
    }
    [task waitUntilExit];
    if (task.terminationStatus != 0) NSLog(@"%@ exited with status %d", executable, task.terminationStatus);
    return task.terminationStatus == 0;
}

static BOOL sendPresence(BOOL active, NSString *host) {
    NSString *command = active ? @"touch ~/.local/share/t3-desk-alerts/active" :
                                 @"rm -f ~/.local/share/t3-desk-alerts/active";
    return runCommand(@"/usr/bin/ssh", @[@"-nT", @"-oBatchMode=yes", @"-oStrictHostKeyChecking=yes",
                      @"-oConnectTimeout=4", @"-oServerAliveInterval=3",
                      @"-oServerAliveCountMax=1", @"--", host, command]);
}

static BOOL setLocalPublishing(NSString *cli, NSString *baseDir, BOOL enabled) {
    NSMutableArray *args = [@[@"connect", @"publish", @"--base-dir", baseDir] mutableCopy];
    if (!enabled) [args addObject:@"--disable"];
    return runCommand(cli, args);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 2 && strcmp(argv[1], "--status") == 0) {
            NSNumber *idle = idleSeconds();
            BOOL attended = desktopAttended(idle);
            printf("Air in use: %s\nIdle seconds: %.0f\nDesired mobile publishing: %s\n",
                   attended ? "yes" : "no", idle ? idle.doubleValue : -1,
                   attended ? "off" : "on");
            return 0;
        }
        if (argc != 4) return 2;
        NSString *host = @(argv[1]);
        NSString *cli = @(argv[2]), *baseDir = @(argv[3]);
        __block NSNumber *localPublishing = nil;
        __block NSNumber *lastSent = nil;
        __block NSTimeInterval lastAttempt = -100;
        __block BOOL sleeping = NO, screensAsleep = NO;
        void (^update)(void) = ^{
            BOOL active = !sleeping && !screensAsleep && desktopAttended(idleSeconds());
            if (![localPublishing isEqual:@(!active)] && setLocalPublishing(cli, baseDir, !active))
                localPublishing = @(!active);
            NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            if ([lastSent isEqual:@(active)] && (!active || now - lastAttempt < 10)) return;
            if (!lastSent && now - lastAttempt < 5) return;
            lastAttempt = now;
            lastSent = sendPresence(active, host) ? @(active) : nil;
        };
        NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
        for (NSString *name in @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
                                 NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification]) {
            [center addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                            usingBlock:^(NSNotification *note) {
                if ([note.name isEqual:NSWorkspaceWillSleepNotification]) sleeping = YES;
                if ([note.name isEqual:NSWorkspaceDidWakeNotification]) sleeping = NO;
                if ([note.name isEqual:NSWorkspaceScreensDidSleepNotification]) screensAsleep = YES;
                if ([note.name isEqual:NSWorkspaceScreensDidWakeNotification]) screensAsleep = NO;
                update();
            }];
        }
        signal(SIGTERM, SIG_IGN);
        dispatch_source_t termination = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL,
                                                                SIGTERM, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(termination, ^{
            BOOL restored = setLocalPublishing(cli, baseDir, YES);
            BOOL released = sendPresence(NO, host);
            exit(restored && released ? 0 : 1);
        });
        dispatch_resume(termination);
        update();
        [NSTimer scheduledTimerWithTimeInterval:2 repeats:YES block:^(__unused NSTimer *timer) { update(); }];
        [NSRunLoop.mainRunLoop run];
        dispatch_source_cancel(termination);
    }
    return 0;
}
