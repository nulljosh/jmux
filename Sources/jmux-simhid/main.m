// jmux-simhid <udid>: touches, keys and buttons for a booted iOS Simulator, with no Simulator window.
//
// It talks to the device the way Simulator.app does, through SimulatorKit's HID client (an Xcode private
// framework, loaded at run time), so nothing here links against Xcode. jmux starts one per device and
// keeps it running. The first line out is "ready <width px> <height px> <scale>" or "error <why>". Then
// it reads one command per line and answers "ok" or "error <why>". Coordinates are 0 to 1 across the screen.
//
//   tap X Y [ms]             touch down, hold (default 60 ms), lift
//   swipe X1 Y1 X2 Y2 [ms]   drag from one point to the other (default 300 ms)
//   down X Y | move X Y | up X Y
//   button home|lock|side|siri
//   key USAGE MODS           a USB HID keyboard usage (4 is a); MODS 1 holds shift, 2 holds command
// A reply of "soft <why>" is a failure that leaves the helper usable; "error" means start a new one.
//   ui                       "ok " and the frontmost app's accessibility tree as one line of JSON: a flat list
//                            of {role, label, value, id, frame [x y w h] in points, depth}
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <objc/message.h>

// Their shapes, read from Xcode 15's SimulatorKit. A point is divided by the size, so pass a 0-1 point and 1x1.
typedef void *(*MouseFn)(CGPoint *, CGPoint *, uint32_t target, uint64_t nsEventType, CGSize, uint64_t edge);
typedef void *(*ButtonFn)(uint32_t source, uint32_t direction, uint32_t target);
typedef void *(*KeyFn)(uint32_t usage, uint32_t direction);

enum { Digitizer = 0x32, Hardware = 0x33, Down = 1, Up = 2 };
enum { MouseDown = 1, MouseUp = 2, MouseDragged = 6 };

#define MSG(T, ...) ((T (*)(id, SEL, ##__VA_ARGS__))objc_msgSend)

static id client;
static id device;
static dispatch_queue_t queue;
static MouseFn mouse;
static ButtonFn button;
static KeyFn key;

// The accessibility tree, through AccessibilityPlatformTranslation (macOS's bridge to iOS accessibility, which
// Accessibility Inspector uses). Requests go to the device through CoreSimulator.
@interface Bridge : NSObject
@end
@implementation Bridge
- (id)accessibilityTranslationDelegateBridgeCallbackWithToken:(NSString *)token {
  return ^id(id request) {
    __block id response = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    MSG(void, id, dispatch_queue_t, void (^)(id))(device, NSSelectorFromString(@"sendAccessibilityRequestAsync:completionQueue:completionHandler:"), request, queue, ^(id r) {
      response = r;
      dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    return response;
  };
}
- (CGRect)accessibilityTranslationConvertPlatformFrameToSystem:(CGRect)rect withToken:(NSString *)token { return rect; }
- (id)accessibilityTranslationRootParentWithToken:(NSString *)token { return nil; }
@end

static id translator;
static Bridge *bridge;
static NSString *token;

static id attr(id el, NSString *name) { return MSG(id, id)(el, NSSelectorFromString(@"accessibilityAttributeValue:"), name); }

static CGRect frameOf(id el) {
#if defined(__x86_64__)
  return ((CGRect (*)(id, SEL))objc_msgSend_stret)(el, NSSelectorFromString(@"accessibilityFrame"));
#else
  return MSG(CGRect)(el, NSSelectorFromString(@"accessibilityFrame"));
#endif
}

static NSString *text(id v) {
  if (!v || v == NSNull.null) return @"";
  if ([v isKindOfClass:NSString.class]) return v;
  if ([v isKindOfClass:NSAttributedString.class]) return [v string];
  if ([v isKindOfClass:NSNumber.class]) return [v stringValue];
  return @"";
}

static void walk(id el, int depth, NSMutableArray *out) {
  if (depth > 60 || out.count >= 3000) return;
  MSG(void, id)(MSG(id)(el, NSSelectorFromString(@"translation")), NSSelectorFromString(@"setBridgeDelegateToken:"), token);
  NSString *role = text(MSG(id)(el, NSSelectorFromString(@"accessibilityRole")));
  if ([role hasPrefix:@"AX"]) role = [role substringFromIndex:2];
  CGRect f = frameOf(el);
  [out addObject:@{
    @"role": role, @"label": text(MSG(id)(el, NSSelectorFromString(@"accessibilityLabel"))),
    @"value": text(attr(el, @"AXValue")), @"id": text(attr(el, @"AXIdentifier")),
    @"frame": @[@(round(f.origin.x)), @(round(f.origin.y)), @(round(f.size.width)), @(round(f.size.height))],
    @"depth": @(depth),
  }];
  NSArray *kids = attr(el, @"AXChildren");
  if ([kids isKindOfClass:NSArray.class]) for (id k in kids) walk(k, depth + 1, out);
}

static NSString *ui(NSString **json) {
  if (!translator) {
    if (!dlopen("/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation", RTLD_NOW)) return @"no AccessibilityPlatformTranslation on this Mac";
    bridge = [Bridge new];
    token = NSUUID.UUID.UUIDString;
    // Elements ask the shared translators, so all of them need the bridge.
    for (NSString *name in @[@"AXPTranslator", @"AXPTranslator_macOS", @"AXPTranslator_iOS"]) {
      id t = MSG(id)(NSClassFromString(name), NSSelectorFromString(@"sharedInstance"));
      if (!t) continue;
      MSG(void, id)(t, NSSelectorFromString(@"setBridgeTokenDelegate:"), bridge);
      MSG(void, BOOL)(t, NSSelectorFromString(@"setSupportsDelegateTokens:"), YES);
      MSG(void, BOOL)(t, NSSelectorFromString(@"setAccessibilityEnabled:"), YES);
    }
    translator = MSG(id)(NSClassFromString(@"AXPTranslator_iOS"), NSSelectorFromString(@"sharedInstance"));
    if (!translator) return @"no iOS accessibility translator on this Mac";
  }
  // Right after a launch the app may not answer yet: try a few times.
  id app = nil;
  for (int i = 0; i < 4 && !app; i++) {
    app = MSG(id, unsigned int, id)(translator, NSSelectorFromString(@"frontmostApplicationWithDisplayId:bridgeDelegateToken:"), 0, token);
    if (!app) usleep(500000);
  }
  if (!app) return @"no app on screen answered (is the simulator still starting?)";
  MSG(void, id)(app, NSSelectorFromString(@"setBridgeDelegateToken:"), token);
  id root = MSG(id, id)(translator, NSSelectorFromString(@"macPlatformElementFromTranslation:"), app);
  if (!root) return @"no accessibility element for the app";
  NSMutableArray *out = [NSMutableArray array];
  walk(root, 0, out);
  NSData *d = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
  *json = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"[]";
  return nil;
}

static void out(NSString *s) { printf("%s\n", s.UTF8String); fflush(stdout); }

// Send one message and wait for SimulatorKit to take it. NULL (a drag too soon after the last) is skipped.
static NSString *send(void *msg) {
  if (!msg) return nil;
  __block NSString *failed = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  ((void (*)(id, SEL, void *, BOOL, dispatch_queue_t, void (^)(NSError *)))objc_msgSend)(
      client, NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:"), msg, YES, queue,
      ^(NSError *e) {
        if (e) failed = [e.localizedDescription copy];
        dispatch_semaphore_signal(done);
      });
  if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC))) return @"the simulator didn't answer";
  return failed;
}

static NSString *touch(double x, double y, uint64_t type) {
  CGPoint p = CGPointMake(fmin(fmax(x, 0), 1), fmin(fmax(y, 0), 1));
  return send(mouse(&p, NULL, Digitizer, type, CGSizeMake(1, 1), 0));
}

static NSString *press(void *(^make)(uint32_t direction)) {
  NSString *e = send(make(Down));
  return e ?: send(make(Up));
}

static NSString *run(NSArray<NSString *> *f) {
  NSString *cmd = f.firstObject;
  double v[5] = {0};
  for (NSUInteger i = 1; i < f.count && i < 6; i++) v[i - 1] = f[i].doubleValue;
  if ([cmd isEqual:@"down"]) return touch(v[0], v[1], MouseDown);
  if ([cmd isEqual:@"move"]) return touch(v[0], v[1], MouseDragged);
  if ([cmd isEqual:@"up"]) return touch(v[0], v[1], MouseUp);
  if ([cmd isEqual:@"tap"]) {
    NSString *e = touch(v[0], v[1], MouseDown);
    if (e) return e;
    usleep((useconds_t)(f.count > 3 ? v[2] : 60) * 1000);
    return touch(v[0], v[1], MouseUp);
  }
  if ([cmd isEqual:@"swipe"]) {
    double ms = f.count > 5 ? fmax(v[4], 50) : 300;
    int steps = (int)fmax(ms / 20, 2);
    NSString *e = touch(v[0], v[1], MouseDown);
    for (int i = 1; !e && i <= steps; i++) {
      usleep(20000);
      double t = (double)i / steps;
      e = touch(v[0] + (v[2] - v[0]) * t, v[1] + (v[3] - v[1]) * t, MouseDragged);
    }
    if (!e) usleep(20000);
    return e ?: touch(v[2], v[3], MouseUp);
  }
  if ([cmd isEqual:@"button"] && f.count > 1) {
    NSDictionary *sources = @{@"home": @0, @"lock": @1, @"side": @0xbb8, @"siri": @0x400002};
    NSNumber *s = sources[f[1]];
    if (!s) return @"soft buttons are home, lock, side and siri";
    return press(^void *(uint32_t d) { return button(s.unsignedIntValue, d, Hardware); });
  }
  if ([cmd isEqual:@"key"] && f.count > 1) {
    uint32_t usage = (uint32_t)v[0];
    int mods = f.count > 2 ? (int)v[1] : 0;
    BOOL shift = mods & 1, command = mods & 2;
    NSString *e = shift ? send(key(225, Down)) : nil;
    if (!e && command) e = send(key(227, Down));
    if (!e) e = press(^void *(uint32_t d) { return key(usage, d); });
    if (command) { NSString *e2 = send(key(227, Up)); e = e ?: e2; }
    if (shift) { NSString *e2 = send(key(225, Up)); e = e ?: e2; }
    return e;
  }
  return [NSString stringWithFormat:@"soft unknown command %@", cmd];
}

int main(int argc, const char *argv[]) {
  @autoreleasepool {
    if (argc < 2) { out(@"error usage: jmux-simhid <udid>"); return 2; }
    NSString *udid = [NSString stringWithUTF8String:argv[1]];
    NSString *dev = NSProcessInfo.processInfo.environment[@"DEVELOPER_DIR"];
    if (!dev.length) dev = @"/Applications/Xcode.app/Contents/Developer";
    if (!dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW)) {
      out(@"error CoreSimulator isn't installed (install Xcode)"); return 1;
    }
    void *kit = dlopen([dev stringByAppendingPathComponent:@"Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit"].fileSystemRepresentation, RTLD_NOW);
    mouse = kit ? (MouseFn)dlsym(kit, "IndigoHIDMessageForMouseNSEvent") : NULL;
    button = kit ? (ButtonFn)dlsym(kit, "IndigoHIDMessageForButton") : NULL;
    key = kit ? (KeyFn)dlsym(kit, "IndigoHIDMessageForKeyboardArbitrary") : NULL;
    if (!mouse || !button || !key) { out([NSString stringWithFormat:@"error no SimulatorKit in %@", dev]); return 1; }

    NSError *err = nil;
    id ctx = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(NSClassFromString(@"SimServiceContext"),
        NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:"), dev, &err);
    id set = ctx ? ((id (*)(id, SEL, NSError **))objc_msgSend)(ctx, NSSelectorFromString(@"defaultDeviceSetWithError:"), &err) : nil;
    NSDictionary *byUDID = set ? ((id (*)(id, SEL))objc_msgSend)(set, NSSelectorFromString(@"devicesByUDID")) : nil;
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:udid];
    device = uuid ? byUDID[uuid] : nil;
    if (!device) { out([NSString stringWithFormat:@"error no simulator %@", udid]); return 1; }
    id type = ((id (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"deviceType"));
    CGSize px = ((CGSize (*)(id, SEL))objc_msgSend)(type, NSSelectorFromString(@"mainScreenSize"));
    float scale = ((float (*)(id, SEL))objc_msgSend)(type, NSSelectorFromString(@"mainScreenScale"));
    Class hid = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient");
    client = hid ? ((id (*)(id, SEL, id, NSError **))objc_msgSend)([hid alloc], NSSelectorFromString(@"initWithDevice:error:"), device, &err) : nil;
    if (!client) { out([NSString stringWithFormat:@"error can't reach the simulator: %@", err.localizedDescription ?: @"no HID client"]); return 1; }
    queue = dispatch_queue_create("jmux.simhid", DISPATCH_QUEUE_SERIAL);
    out([NSString stringWithFormat:@"ready %g %g %g", px.width, px.height, scale > 0 ? scale : 1]);

    char line[4096];
    while (fgets(line, sizeof line, stdin)) {
      @autoreleasepool {
        NSString *raw = [NSString stringWithUTF8String:line];
        if (!raw) { out(@"error not UTF-8"); continue; }
        NSString *l = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!l.length) { out(@"ok"); continue; }
        NSArray *f = [l componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([f.firstObject isEqual:@"ui"]) {
          NSString *json = nil, *e = ui(&json);
          out(e ? [@"soft " stringByAppendingString:e] : [@"ok " stringByAppendingString:json]);
          continue;
        }
        NSString *e = run(f);
        out(!e ? @"ok" : [e hasPrefix:@"soft "] ? e : [@"error " stringByAppendingString:e]);
      }
    }
  }
  return 0;
}
