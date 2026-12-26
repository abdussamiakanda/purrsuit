// Purrsuit.exe --test FOLDER checks the drawing, sounds, behaviour and frame timing, and
// writes report.txt and pictures to FOLDER. The exit code is 0 if all is well.
#pragma once
#include <cstdarg>
#include <cstdio>
#include <map>

inline bool saveBitmap(const std::wstring &path, const uint8_t *pixels, int w, int h) {
    FILE *f = _wfopen(path.c_str(), L"wb");
    if (!f) return false;
    const uint32_t bytes = uint32_t(w) * h * 4;
    BITMAPFILEHEADER a = {0x4D42, DWORD(sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER) + bytes), 0, 0, sizeof(BITMAPFILEHEADER) + sizeof(BITMAPINFOHEADER)};
    BITMAPINFOHEADER b = {sizeof b, w, -h, 1, 32, BI_RGB, bytes, 0, 0, 0, 0};
    fwrite(&a, sizeof a, 1, f);
    fwrite(&b, sizeof b, 1, f);
    fwrite(pixels, 1, bytes, f);
    return fclose(f) == 0;
}

inline int selfTest(const std::wstring &folder) {
    FILE *report = _wfopen((folder + L"\\report.txt").c_str(), L"w");
    if (!report) return 2;
    int failures = 0;
    auto check = [&](bool ok, const char *format, ...) {
        va_list v;
        va_start(v, format);
        fputs(ok ? "ok      " : "FAILED  ", report);
        vfprintf(report, format, v);
        fputc('\n', report);
        fflush(report);
        va_end(v);
        if (!ok) failures++;
    };

    // The same scenes as `Purrsuit --bench` on the Mac, to compare the two.
    static App app;
    app.testing = true;
    app.testMouse = {500, -400};
    app.sounds.volume = 0.01;
    if (!app.start()) { check(false, "Direct3D starts"); fclose(report); return 1; }
    check(true, "Direct3D starts on %ls", app.renderer.adapter.c_str());
    Pose washing = poses::sit();
    washing.washR = 1; washing.wipe = 0.6; washing.eyes = 0;
    const struct { const wchar_t *name; Pose pose; double yaw; const char *coat; } scenes[] = {
        {L"sit", poses::sit(), -0.85, "orange"}, {L"walk", poses::stand(), -0.3, "silver"}, {L"away", poses::stand(), 1.4, "calico"},
        {L"loaf", poses::loaf(), -0.4, "tortie"}, {L"sleep", poses::sleep(), -0.4, "grey"}, {L"wash", washing, -1.3, "tuxedo"},
        {L"crouch", poses::crouch(), -2.8, "siamese"}, {L"leap", poses::leap(), 0.3, "black"}};
    const int w = 528, h = 432;
    std::vector<uint8_t> px(size_t(w) * h * 4);
    for (auto &s : scenes) {
        Figure f;
        f.pose = s.pose; f.yaw = s.yaw; f.headYaw = s.yaw - 0.3; f.nearSide = std::cos(s.yaw) >= 0 ? 1 : -1;
        f.height = lstrcmpW(s.name, L"leap") ? 0 : 20;
        CatRenderer &r = app.renderer;
        bool drawn = r.draw(f, {}, Coat::named(s.coat), 2.4, {264, 86.4}, w, h, px.data(), w * 4);
        r.milliseconds = 0;
        for (int i = 0; i < 20 && drawn; i++) drawn = r.draw(f, {}, Coat::named(s.coat), 2.4, {264, 86.4}, w, h, px.data(), w * 4);
        size_t solid = 0, edge = 0;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            const uint8_t a = px[(size_t(y) * w + x) * 4 + 3];
            solid += a > 250;
            edge += a > 25 && (x == 0 || y == 0 || x == w - 1 || y == h - 1);
        }
        saveBitmap(folder + L"\\" + s.name + L".bmp", px.data(), w, h);
        const double share = 100.0 * double(solid) / (w * h);
        check(drawn && share > 3 && share < 40 && !edge, "draws %-6ls the cat fills %.0f%% of the picture, %.1f ms", s.name, share, r.milliseconds);
    }
    // Drawn small and enlarged, as on a slow graphics chip, it should still be the same cat.
    std::vector<uint8_t> enlarged = px;
    double off = 0;
    Figure f;
    app.renderer.draw(f, {}, Coat::all()[0], 2.4, {264, 86.4}, w, h, px.data(), w * 4);
    const bool stretched = app.renderer.draw(f, {}, Coat::all()[0], 2.4, {264, 86.4}, w, h, enlarged.data(), w * 4, 1.2);
    for (size_t i = 0; i < px.size(); i++) off += std::abs(int(px[i]) - int(enlarged[i]));
    off /= double(px.size());
    saveBitmap(folder + L"\\enlarged.bmp", enlarged.data(), w, h);
    check(stretched && off < 4, "enlarges a smaller drawing, average difference %.1f of 255", off);

    check(SoundBox::complete(), "every kind of sound has a recording in the .exe");
    // A computer without speakers, such as a build server, is no reason to fail.
    fprintf(report, "note    sound output: %s\n", app.sounds.open() ? "opened" : "none found");

    // Twenty minutes of random cursor movement.
    Point mouse{500, 500}, step{};
    CatBrain cat({400, 450}, mouse);
    std::map<int, int> seen;
    double lowest = 0;
    bool sane = true;
    for (int i = 0; i < 72000; i++) {
        if (i % 120 == 0) step = randomIn(0, 1) < 0.4 ? Point{randomIn(-25, 25), randomIn(-15, 15)} : Point{};
        if (i % 24000 > 16000) step = {};
        mouse = {clampTo(mouse.x + step.x, 0, 1600), clampTo(mouse.y + step.y, 0, 1000)};
        cat.update(1.0 / 60, mouse, {0, 0, 1600, 1000});
        cat.sounds.clear();
        seen[int(cat.state)]++;
        lowest = std::min(lowest, Rig::lowestPoint(cat.figure));
        sane = sane && std::isfinite(cat.figure.pose.headX + cat.figure.yaw) && cat.pos.x > -120 && cat.pos.x < 1720 && cat.pos.y > -120 && cat.pos.y < 1120;
    }
    check(sane && lowest > -1, "behaves for twenty minutes, in %d different states", int(seen.size()));

    // The real window: is the cat on the screen, and does it keep time?
    app.cat = CatBrain({300, -500}, app.testMouse);
    app.cat.scale = 0.8;
    std::map<bool, std::vector<double>> gaps;
    double began = App::seconds(), last = began;
    while (last - began < 8) {
        const double t = last - began;
        app.testMouse = t < 5 ? Point{500 + 250 * std::cos(t * 1.6), -350 + 150 * std::sin(t * 1.6)} : Point{500, -350};
        MSG m;
        while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) DispatchMessageW(&m);
        app.tick();
        const bool full = app.cat.frameRate() == 60;
        app.waitForFrame();
        const double now = App::seconds();
        gaps[full].push_back((now - last) * 1000);
        last = now;
    }
    for (auto &g : gaps) {
        std::sort(g.second.begin(), g.second.end());
        fprintf(report, "note    %s: typical gap between frames %.1f ms, worst 5%% %.1f ms\n", g.first ? "moving" : "resting",
                g.second[g.second.size() / 2], g.second[g.second.size() * 95 / 100]);
    }
    const RECT r = app.placed;
    Picture shot;
    const HDC screen = GetDC(nullptr);
    const int sw = r.right - r.left, sh = r.bottom - r.top;
    size_t same = 0, cats = 0;
    const bool readable = shot.resize(sw, sh) && BitBlt(shot.dc, 0, 0, sw, sh, screen, r.left, r.top, SRCCOPY | CAPTUREBLT);
    if (readable) {
        GdiFlush();
        for (int i = 0; i < sw * sh; i++) {
            const uint8_t *a = app.frame.pixels + size_t(i) * 4, *b = shot.pixels + size_t(i) * 4;
            if (a[3] < 255) continue;
            cats++;
            same += std::abs(a[0] - b[0]) < 12 && std::abs(a[1] - b[1]) < 12 && std::abs(a[2] - b[2]) < 12;
        }
        for (int i = 0; i < sw * sh; i++) shot.pixels[size_t(i) * 4 + 3] = 255;
        saveBitmap(folder + L"\\screen.bmp", shot.pixels, sw, sh);
    }
    ReleaseDC(nullptr, screen);
    if (readable) check(cats > 500 && same > cats * 9 / 10, "the cat is on the screen: %d of its %d solid pixels are there", int(same), int(cats));
    else fprintf(report, "note    not allowed to look at the screen, so the cat's window was not checked\n");

    fprintf(report, failures ? "%d FAILED\n" : "all ok\n", failures);
    fclose(report);
    return failures ? 1 : 0;
}
