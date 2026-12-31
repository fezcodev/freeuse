// A sharp 1600x1000 screen at two pixels per point, as the only screen, for as long as this runs.
#import <AppKit/AppKit.h>
@interface NSObject (Private)
- (instancetype)initWithWidth:(NSUInteger)w height:(NSUInteger)h refreshRate:(double)r;
- (instancetype)initWithDescriptor:(id)d;
- (BOOL)applySettings:(id)s;
@end
int main(void) {
  @autoreleasepool {
    [NSApplication sharedApplication];
    CGDirectDisplayID old = CGMainDisplayID();
    NSObject *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
    [d setValue:@"Shots" forKey:@"name"];
    [d setValue:@3200 forKey:@"maxPixelsWide"]; [d setValue:@2000 forKey:@"maxPixelsHigh"];
    [d setValue:[NSValue valueWithSize:NSMakeSize(345, 216)] forKey:@"sizeInMillimeters"];
    [d setValue:@0x1234 forKey:@"productID"]; [d setValue:@0x3456 forKey:@"vendorID"]; [d setValue:@1 forKey:@"serialNum"];
    [d setValue:dispatch_get_main_queue() forKey:@"queue"];
    id v = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
    NSObject *s = [NSClassFromString(@"CGVirtualDisplaySettings") new];
    [s setValue:@1 forKey:@"hiDPI"];
    [s setValue:@[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1600 height:1000 refreshRate:60]] forKey:@"modes"];
    BOOL ok = [v applySettings:s];
    CGDirectDisplayID new = [[v valueForKey:@"displayID"] unsignedIntValue];
    sleep(2);
    CGDisplayConfigRef c; CGBeginDisplayConfiguration(&c);
    CGConfigureDisplayOrigin(c, new, 0, 0);
    CGConfigureDisplayOrigin(c, old, 1600, 0);
    CGError e = CGCompleteDisplayConfiguration(c, kCGConfigureForSession);
    sleep(2);
    CGDisplayModeRef m = CGDisplayCopyDisplayMode(new);
    printf("applied %d, display %u, arranged %d, main %u, %zux%zu points, %zu pixels wide\n", ok, new, e, CGMainDisplayID(), CGDisplayModeGetWidth(m), CGDisplayModeGetHeight(m), CGDisplayModeGetPixelWidth(m));
    fflush(stdout);
    [NSApp run];
    (void)v;
  }
}
