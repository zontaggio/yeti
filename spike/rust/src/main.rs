use objc2::{MainThreadMarker, MainThreadOnly, rc::Retained};
use objc2_app_kit::*;
use objc2_foundation::*;
use objc2_web_kit::*;
fn main() {
    let mtm = MainThreadMarker::new().unwrap();
    let app = NSApplication::sharedApplication(mtm);
    app.setActivationPolicy(NSApplicationActivationPolicy::Regular);
    let r = |x, y, w, h| NSRect::new(NSPoint::new(x, y), NSSize::new(w, h));
    let w = unsafe { NSWindow::initWithContentRect_styleMask_backing_defer(NSWindow::alloc(mtm), r(200., 200., 1100., 720.),
        NSWindowStyleMask::Titled | NSWindowStyleMask::Closable | NSWindowStyleMask::Resizable, NSBackingStoreType::Buffered, false) };
    unsafe { w.setReleasedWhenClosed(false) };
    let root = NSView::new(mtm);
    w.setContentView(Some(&root));
    let mut views: Vec<Retained<WKWebView>> = vec![];
    for u in std::env::args().skip(1) {
        let cfg = unsafe { WKWebViewConfiguration::new(mtm) };
        let v = unsafe { WKWebView::initWithFrame_configuration(WKWebView::alloc(mtm), r(220., 0., 880., 720.), &cfg) };
        let url = NSURL::URLWithString(&NSString::from_str(&u)).unwrap();
        unsafe { v.loadRequest(&NSURLRequest::requestWithURL(&url)) };
        root.addSubview(&v);
        views.push(v);
    }
    w.makeKeyAndOrderFront(None);
    app.run();
}
