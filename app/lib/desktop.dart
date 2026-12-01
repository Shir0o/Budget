import 'dart:ui' show Size;

/// The width above which the app can be the window rather than the phone app;
/// [isWindowSize] also requires a window's height.
const desktopBreakpoint = 900.0;

/// The shortest window the layout is used at. A phone on its side is wide but
/// not tall, and has no room for a 60 px toolbar and a 240 px sidebar above
/// the month: a slab phone in landscape reports 360–460 dp of height, while a
/// tablet or a desktop window reports 600 or more.
const desktopMinHeight = 600.0;

/// Whether [size] is the window rather than the phone app: wide enough for
/// the toolbar and the sidebar, and tall enough that it is not a phone held
/// sideways.
///
/// Width alone still picks the layout — below [desktopBreakpoint] it is the
/// phone app — and the height guard only keeps a landscape phone from being
/// mistaken for a window. A Pixel 8 in landscape is 915 × 412 dp: past the
/// width breakpoint, but 412 dp tall, so it stays the phone app with its
/// bottom navigation. A 1024 × 768 tablet is tall enough, so it is the window.
bool isWindowSize(Size size) =>
    size.width >= desktopBreakpoint && size.height >= desktopMinHeight;
