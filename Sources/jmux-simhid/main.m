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
//   key USAGE SHIFT          a USB HID keyboard usage (4 is a), with shift held if SHIFT is 1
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

static id client;
static dispatch_queue_t queue;
static MouseFn mouse;
static ButtonFn button;
static KeyFn key;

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
    if (!s) return @"buttons are home, lock, side and siri";
    return press(^void *(uint32_t d) { return button(s.unsignedIntValue, d, Hardware); });
  }
  if ([cmd isEqual:@"key"] && f.count > 1) {
    uint32_t usage = (uint32_t)v[0];
    BOOL shift = f.count > 2 && v[1] == 1;
    NSString *e = shift ? send(key(225, Down)) : nil;
    if (!e) e = press(^void *(uint32_t d) { return key(usage, d); });
    if (shift) { NSString *e2 = send(key(225, Up)); e = e ?: e2; }
    return e;
  }
  return [NSString stringWithFormat:@"unknown command %@", cmd];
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
    id device = uuid ? byUDID[uuid] : nil;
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
        NSString *e = run(f);
        out(e ? [@"error " stringByAppendingString:e] : @"ok");
      }
    }
  }
  return 0;
}
