package main

/*
#cgo CFLAGS: -x objective-c -fobjc-arc
#cgo LDFLAGS: -framework AppKit -framework WebKit
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
static NSWindow *w; static NSMutableArray *views;
static void setup(void){ NSApplication *a=[NSApplication sharedApplication]; [a setActivationPolicy:NSApplicationActivationPolicyRegular];
 w=[[NSWindow alloc] initWithContentRect:NSMakeRect(200,200,1100,720) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO]; w.contentView=[NSView new]; views=[NSMutableArray new]; }
static void add(const char*u){ WKWebView*v=[[WKWebView alloc] initWithFrame:NSMakeRect(220,0,880,720)]; [v loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:@(u)]]]; [w.contentView addSubview:v]; [views addObject:v]; }
static void run(void){ [w makeKeyAndOrderFront:nil]; [NSApp run]; }
*/
import "C"
import ("os"; "runtime")
func init() { runtime.LockOSThread() }
func main() { C.setup(); for _, u := range os.Args[1:] { C.add(C.CString(u)) }; C.run() }
