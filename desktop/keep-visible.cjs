// Raise only passive overlays; never activate or show a hidden window. While a fullscreen app runs
// (raise=false) the z-order stays untouched: re-raising over a game disturbs its fullscreen presentation.
module.exports = function keepVisible(windows, raise = true) {
  for (const win of windows) {
    if (!win || win.isDestroyed() || !win.isVisible() || win.isMinimized()) continue;
    if (win.isFocusable()) continue;
    if (!win.isAlwaysOnTop()) win.setAlwaysOnTop(true, 'screen-saver');
    if (raise) win.moveTop();
  }
};
