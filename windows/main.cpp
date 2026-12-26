// Purrsuit for Windows: the overlay window, the tray menu and the frame loop.
#include <windows.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shellscalingapi.h>
#include "CatRenderer.h"
#include "SoundBox.h"

/// Settings live in the registry, under HKEY_CURRENT_USER\Software\Purrsuit.
namespace settings {
constexpr wchar_t key[] = L"Software\\Purrsuit";
constexpr wchar_t loginKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";

inline std::wstring text(const wchar_t *name, const wchar_t *fallback, const wchar_t *at = key) {
    wchar_t v[1024];
    DWORD size = sizeof v;
    return RegGetValueW(HKEY_CURRENT_USER, at, name, RRF_RT_REG_SZ, nullptr, v, &size) == ERROR_SUCCESS ? v : fallback;
}
inline double number(const wchar_t *name, double fallback) {
    const double v = _wtof(text(name, L"-1").c_str());
    return v >= 0 ? v : fallback;
}
inline void set(const wchar_t *name, const std::wstring &v, const wchar_t *at = key) {
    RegSetKeyValueW(HKEY_CURRENT_USER, at, name, REG_SZ, v.c_str(), DWORD((v.size() + 1) * sizeof(wchar_t)));
}
}

/// A bitmap that code can write to and Windows can draw from. Premultiplied BGRA, top row first.
class Picture {
public:
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    uint8_t *pixels = nullptr;
    int width = 0, height = 0;

    Picture() = default;
    ~Picture() { clear(); }
    Picture(const Picture &) = delete;
    Picture &operator=(const Picture &) = delete;
    void clear() {
        if (dc) DeleteDC(dc);
        if (bitmap) DeleteObject(bitmap);
        dc = nullptr; bitmap = nullptr; pixels = nullptr; width = height = 0;
    }
    bool resize(int w, int h) {
        if (w == width && h == height) return true;
        clear();
        BITMAPINFO i = {};
        i.bmiHeader = {sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
        dc = CreateCompatibleDC(nullptr);
        void *bits = nullptr;
        bitmap = CreateDIBSection(nullptr, &i, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!dc || !bitmap) { clear(); return false; }
        SelectObject(dc, bitmap);
        pixels = static_cast<uint8_t *>(bits);
        width = w; height = h;
        return true;
    }
};

class App {
public:
    bool testing = false;                 // driven by SelfTest.h: a made-up cursor and no tray icon or saved settings
    Point testMouse;
    HWND overlay = nullptr;
    CatRenderer renderer;
    SoundBox sounds;
    CatBrain cat{{0, 0}, {0, 0}};
    Picture frame;
    RECT placed = {};                     // where the overlay is, px

    bool start() {
        const HINSTANCE self = GetModuleHandleW(nullptr);
        WNDCLASSW c = {};
        c.lpfnWndProc = handle;
        c.hInstance = self;
        c.lpszClassName = L"Purrsuit";
        c.hIcon = LoadIconW(self, MAKEINTRESOURCEW(APP_ICON));
        RegisterClassW(&c);
        // One hidden window owns the tray icon and its menu; the cat has another, which never takes a click.
        menuWindow = CreateWindowExW(WS_EX_TOOLWINDOW, L"Purrsuit", L"Purrsuit", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, self, nullptr);
        overlay = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
                                  L"Purrsuit", L"Purrsuit", WS_POPUP, 0, 0, 1, 1, nullptr, nullptr, self, nullptr);
        if (!menuWindow || !overlay || !renderer.start()) return false;
        SetWindowLongPtrW(menuWindow, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));

        measureScreen();
        const Point m = mouse();
        cat = CatBrain({m.x - 160, m.y - 60}, m);
        applySettings();
        if (!testing) {
            taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
            addTrayIcon();
        }
        timer = CreateWaitableTimerExW(nullptr, nullptr, 2 /* high resolution */, TIMER_ALL_ACCESS);
        if (!timer) timer = CreateWaitableTimerExW(nullptr, nullptr, 0, TIMER_ALL_ACCESS);
        lastTick = seconds();
        tick();
        ShowWindow(overlay, SW_SHOWNOACTIVATE);
        return true;
    }

    void run() {
        MSG m;
        while (true) {
            while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) {
                if (m.message == WM_QUIT) return;
                TranslateMessage(&m);
                DispatchMessageW(&m);
            }
            if (hidden) { WaitMessage(); lastTick = seconds(); continue; }
            tick();
            waitForFrame();
        }
    }

    void tick() {
        const double now = seconds(), dt = clampTo(now - lastTick, 1e-4, 0.1);
        lastTick = now;
        cat.update(dt, mouse(), screenAround(mouse()));
        place();
        for (Sound s : cat.sounds) sounds.play(s);
        cat.sounds.clear();
        sounds.update(cat.isPurring(), dt);
        // The taskbar is a topmost window too, and comes forward when it is used.
        if (now - raised > 1) {
            SetWindowPos(overlay, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
            raised = now;
        }
    }

    /// Waits for the screen to refresh, so each frame is shown for equally long.
    void waitForFrame() {
        const double now = seconds();
        if (now - checked > 1) {
            checked = now;
            DWM_TIMING_INFO t = {};
            t.cbSize = sizeof t;
            refresh = SUCCEEDED(DwmGetCompositionTimingInfo(nullptr, &t)) && t.rateRefresh.uiDenominator
                ? clampTo(double(t.rateRefresh.uiNumerator) / t.rateRefresh.uiDenominator, 24, 1000) : 60;
            SYSTEM_POWER_STATUS p = {};
            saving = GetSystemPowerStatus(&p) && p.SystemStatusFlag == 1;
        }
        const double fps = std::min(saving ? 30.0 : 60.0, cat.frameRate());
        const int refreshes = std::max(1, int(std::lround(refresh / fps)));
        for (int i = 0; i < refreshes && SUCCEEDED(DwmFlush()); i++) {}
        // Nothing to wait for (a locked session, some virtual machines): keep time ourselves.
        const double left = lastTick + 0.75 * refreshes / refresh - seconds();
        if (left > 0) {
            LARGE_INTEGER due;
            due.QuadPart = -LONGLONG((left + 0.25 * refreshes / refresh) * 1e7);
            if (timer && SetWaitableTimer(timer, &due, 0, nullptr, nullptr, FALSE)) WaitForSingleObject(timer, 200);
            else Sleep(DWORD(left * 1000));
        }
    }

    static double seconds() {
        static const double unit = [] { LARGE_INTEGER f; QueryPerformanceFrequency(&f); return 1.0 / double(f.QuadPart); }();
        LARGE_INTEGER t;
        QueryPerformanceCounter(&t);
        return double(t.QuadPart) * unit;
    }

private:
    static constexpr UINT trayMessage = WM_APP + 1;
    enum { coatItem = 100, sizeItem = 200, speedItem = 300, soundItem = 400, stayItem = 1, hideItem, loginItem, quitItem };
    struct Choice { const wchar_t *name; double value; };
    static constexpr Choice sizes[] = {{L"Small", 0.55}, {L"Medium", 0.8}, {L"Large", 1.15}, {L"Huge", 1.7}};
    static constexpr Choice speeds[] = {{L"Lazy", 0.6}, {L"Normal", 1}, {L"Energetic", 1.5}};
    static constexpr Choice volumes[] = {{L"Off", 0}, {L"Quiet", 0.2}, {L"Normal", 0.5}, {L"Loud", 1}};

    HWND menuWindow = nullptr;
    HANDLE timer = nullptr;
    UINT taskbarCreated = 0;
    const Coat *coat = &Coat::all()[0];
    double dots = 1;                      // screen pixels per point; the cat thinks in points
    double lastTick = 0, raised = 0, checked = 0, refresh = 60, retryAt = 0;
    double quality = 2.4;
    bool hidden = false, saving = false, menuOpen = false;
    std::vector<Picture> swatches;

    // Windows counts pixels down from the top; the cat's world has y pointing up.

    Point mouse() {
        if (testing) return testMouse;
        POINT p;
        if (GetCursorPos(&p)) lastMouse = {p.x / dots, -p.y / dots};   // fails on the lock screen
        return lastMouse;
    }
    Point lastMouse;

    Rect screenAround(Point p) const {
        MONITORINFO i = {};
        i.cbSize = sizeof i;
        GetMonitorInfoW(MonitorFromPoint({LONG(std::lround(p.x * dots)), LONG(std::lround(-p.y * dots))}, MONITOR_DEFAULTTONEAREST), &i);
        const RECT &r = i.rcMonitor;
        return {r.left / dots, -r.bottom / dots, r.right / dots, -r.top / dots};
    }

    void measureScreen() {
        UINT x = 96, y = 96;
        GetDpiForMonitor(MonitorFromPoint({0, 0}, MONITOR_DEFAULTTOPRIMARY), MDT_EFFECTIVE_DPI, &x, &y);
        const double before = dots;
        dots = x / 96.0;
        cat.pos.x *= before / dots;
        cat.pos.y *= before / dots;
        if (dots != before) swatches.clear();
    }

    /// Draws the cat and moves its window in one step, so it doesn't jitter.
    void place() {
        const double zoom = cat.scale * dots, x = cat.pos.x * dots, y = cat.pos.y * dots;
        const int w = int(std::ceil(CatRenderer::canvasWidth * zoom)) + 1, h = int(std::ceil(CatRenderer::canvasHeight * zoom)) + 1;
        const double left = std::floor(x - CatRenderer::originX * zoom), bottom = std::floor(y - CatRenderer::originY * zoom);
        if (!frame.resize(w, h)) return;
        if (!renderer.draw(cat.figure, cat.particles, *coat, zoom, {x - left, y - bottom}, w, h, frame.pixels, w * 4, quality)) {
            // The driver restarted or was replaced. Start again, but not on every frame.
            if (lastTick > retryAt) { retryAt = lastTick + 1; renderer.start(); }
            return;
        }
        // A slow graphics chip gets less detail to draw, and more again once it copes easily.
        if (renderer.milliseconds > 11 && quality > 0.7) { quality = std::min(quality, zoom) * 0.8; renderer.milliseconds = 8; }
        else if (renderer.milliseconds < 4 && quality < 2.4) { quality = std::min(2.4, quality * 1.1); renderer.milliseconds = 8; }

        POINT to = {LONG(left), LONG(-(bottom + h))}, from = {0, 0};
        SIZE size = {w, h};
        BLENDFUNCTION blend = {AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(overlay, nullptr, &to, &size, frame.dc, &from, 0, &blend, ULW_ALPHA);
        placed = {to.x, to.y, to.x + w, to.y + h};
    }

    void applySettings() {
        if (testing) return;
        const std::wstring id = settings::text(L"Coat", L"orange");
        coat = &Coat::named(std::string(id.begin(), id.end()));
        cat.scale = clampTo(settings::number(L"Size", 0.8), 0.3, 3);
        cat.speed = clampTo(settings::number(L"Speed", 1), 0.3, 3);
        sounds.volume = clampTo(settings::number(L"Sound", 0.5), 0, 1);
        if (sounds.volume == 0) sounds.silence();
    }

    // Menu

    void addTrayIcon() {
        NOTIFYICONDATAW d = tray();
        d.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
        d.uCallbackMessage = trayMessage;
        LoadIconMetric(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(APP_ICON), LIM_SMALL, &d.hIcon);
        lstrcpyW(d.szTip, L"Purrsuit");
        Shell_NotifyIconW(NIM_ADD, &d);
        if (d.hIcon) DestroyIcon(d.hIcon);
    }
    NOTIFYICONDATAW tray() const {
        NOTIFYICONDATAW d = {};
        d.cbSize = sizeof d;
        d.hWnd = menuWindow;
        d.uID = 1;
        return d;
    }

    template <size_t n> static HMENU choices(const Choice (&list)[n], int first, double current) {
        const HMENU m = CreatePopupMenu();
        for (size_t i = 0; i < n; i++) AppendMenuW(m, MF_STRING | (list[i].value == current ? MF_CHECKED : 0), first + i, list[i].name);
        return m;
    }

    /// The cat itself, sitting, in each coat.
    HMENU coats() {
        const HMENU m = CreatePopupMenu();
        auto &all = Coat::all();
        if (swatches.empty()) {
            swatches = std::vector<Picture>(all.size());
            const double zoom = 0.45 * dots;
            const int w = int(72 * zoom), h = int(80 * zoom);
            for (size_t i = 0; i < all.size(); i++) {
                if (swatches[i].resize(w, h)) renderer.draw(Figure(), {}, all[i], zoom, {33 * zoom, 11 * zoom}, w, h, swatches[i].pixels, w * 4);
            }
            renderer.milliseconds = 8;
        }
        for (size_t i = 0; i < all.size(); i++) {
            AppendMenuW(m, MF_STRING | (&all[i] == coat ? MF_CHECKED : 0), coatItem + i, all[i].name);
            MENUITEMINFOW info = {};
            info.cbSize = sizeof info;
            info.fMask = MIIM_BITMAP;
            info.hbmpItem = swatches[i].bitmap;
            SetMenuItemInfoW(m, UINT(coatItem + i), FALSE, &info);
        }
        return m;
    }

    void showMenu() {
        const HMENU m = CreatePopupMenu();
        AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(coats()), L"Coat");
        AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(choices(sizes, sizeItem, cat.scale)), L"Size");
        AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(choices(speeds, speedItem, cat.speed)), L"Speed");
        AppendMenuW(m, MF_POPUP, reinterpret_cast<UINT_PTR>(choices(volumes, soundItem, sounds.volume)), L"Sound");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, MF_STRING | (cat.staying ? MF_CHECKED : 0), stayItem, L"Stay");
        AppendMenuW(m, MF_STRING | (hidden ? MF_CHECKED : 0), hideItem, L"Hide Cat");
        AppendMenuW(m, MF_STRING | (opensAtLogin() ? MF_CHECKED : 0), loginItem, L"Open at Login");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, MF_STRING, quitItem, L"Quit Purrsuit");
        POINT p;
        GetCursorPos(&p);
        // Without these two, the menu would stay open when you click elsewhere.
        SetForegroundWindow(menuWindow);
        SetTimer(menuWindow, 1, 16, nullptr);   // the menu runs its own loop; this keeps the cat moving meanwhile
        menuOpen = true;
        const int chosen = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, p.x, p.y, 0, menuWindow, nullptr);
        menuOpen = false;
        KillTimer(menuWindow, 1);
        PostMessageW(menuWindow, WM_NULL, 0, 0);
        DestroyMenu(m);
        if (chosen) choose(chosen);
    }

    void choose(int id) {
        if (id >= soundItem) settings::set(L"Sound", std::to_wstring(volumes[id - soundItem].value));
        else if (id >= speedItem) settings::set(L"Speed", std::to_wstring(speeds[id - speedItem].value));
        else if (id >= sizeItem) settings::set(L"Size", std::to_wstring(sizes[id - sizeItem].value));
        else if (id >= coatItem) { const std::string s = Coat::all()[id - coatItem].id; settings::set(L"Coat", std::wstring(s.begin(), s.end())); }
        else if (id == stayItem) cat.staying = !cat.staying;
        else if (id == hideItem) {
            hidden = !hidden;
            if (hidden) sounds.silence();
            ShowWindow(overlay, hidden ? SW_HIDE : SW_SHOWNOACTIVATE);
        } else if (id == loginItem) {
            if (opensAtLogin()) RegDeleteKeyValueW(HKEY_CURRENT_USER, settings::loginKey, L"Purrsuit");
            else settings::set(L"Purrsuit", ownPath(), settings::loginKey);
        } else if (id == quitItem) DestroyWindow(menuWindow);
        applySettings();
    }

    static std::wstring ownPath() {
        std::vector<wchar_t> p(32768);
        GetModuleFileNameW(nullptr, p.data(), DWORD(p.size()));
        return L"\"" + std::wstring(p.data()) + L"\"";
    }
    static bool opensAtLogin() { return settings::text(L"Purrsuit", L"", settings::loginKey) == ownPath(); }

    static LRESULT CALLBACK handle(HWND w, UINT message, WPARAM a, LPARAM b) {
        auto *app = reinterpret_cast<App *>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (!app) return DefWindowProcW(w, message, a, b);
        if (message == app->taskbarCreated && message) { app->addTrayIcon(); return 0; }   // Explorer restarted
        switch (message) {
        case trayMessage:
            if (app->menuOpen) return 0;
            if (LOWORD(b) == WM_RBUTTONUP || LOWORD(b) == WM_LBUTTONUP) app->showMenu();
            return 0;
        case WM_TIMER: if (!app->hidden) app->tick(); return 0;
        case WM_DISPLAYCHANGE: case WM_DPICHANGED: case WM_SETTINGCHANGE: app->measureScreen(); return 0;
        case WM_DESTROY: {
            NOTIFYICONDATAW d = app->tray();
            Shell_NotifyIconW(NIM_DELETE, &d);
            PostQuitMessage(0);
            return 0;
        }
        }
        return DefWindowProcW(w, message, a, b);
    }
};

#include "SelfTest.h"

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
    int n = 0;
    wchar_t **words = CommandLineToArgvW(GetCommandLineW(), &n);
    if (n == 3 && !lstrcmpW(words[1], L"--test")) return selfTest(words[2]);

    CreateMutexW(nullptr, FALSE, L"Local\\Purrsuit");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;   // One cat is enough.
    static App app;
    if (!app.start()) {
        MessageBoxW(nullptr, L"Purrsuit could not start Direct3D. Updating the graphics driver may help.", L"Purrsuit", MB_ICONWARNING);
        return 1;
    }
    app.run();
    return 0;
}
