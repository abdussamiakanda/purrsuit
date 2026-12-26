// Plays the cat's recordings with XAudio2, which is part of Windows 10 and 11.
#pragma once
#include <xaudio2.h>
#include <atomic>
#include <cstring>
#include <memory>
#include "CatBrain.h"
#include "Resources.h"

class SoundBox : IXAudio2EngineCallback {
public:
    /// 0 is off.
    double volume = 0.5;

    ~SoundBox() { close(); }

    void play(Sound sound) {
        if (volume <= 0 || !open()) return;
        std::vector<Clip *> idle;
        for (auto &c : clips) if (c->kind == int(sound) && !playing(*c)) idle.push_back(c.get());
        if (idle.empty()) return;
        Clip &c = *idle[std::min(idle.size() - 1, size_t(randomIn(0, double(idle.size()))))];
        c.voice->SetVolume(float(volume * randomIn(0.8, 1)));
        begin(c);
    }

    /// Call once a frame: fades the purr in and out, and lets the sound chip rest when all is quiet.
    void update(bool purring, double dt) {
        const double goal = purring ? volume * 0.8 : 0;
        if (goal > 0 && purrLevel == 0 && open() && purr) begin(*purr);
        if (!engine) return;
        const double most = std::max(volume, 0.2) * 0.8 * dt / (goal > purrLevel ? 0.6 : 0.9);
        purrLevel += clampTo(goal - purrLevel, -most, most);
        if (purr && playing(*purr)) {
            purr->voice->SetVolume(float(purrLevel));
            if (purrLevel <= 0) stop(*purr);
        }
        bool busy = purr && playing(*purr);
        for (auto &c : clips) busy = busy || playing(*c);
        quietFor = busy ? 0 : quietFor + dt;
        if (running && quietFor > 1) { engine->StopEngine(); running = false; }
        if (failed) close();   // The sound device went away; opened again for the next sound.
    }

    void silence() {
        purrLevel = 0;
        if (purr) stop(*purr);
        for (auto &c : clips) stop(*c);
    }

    /// Whether every kind of sound has a readable recording inside the .exe.
    static bool complete() {
        for (int kind = 0; kind < soundCount; kind++) if (!Wave(100 + kind * 10 + 1).valid()) return false;
        return Wave(PURR).valid();
    }

    bool open() {
        if (engine) return true;
        // Without speakers, don't keep trying every frame.
        if (GetTickCount64() < nextTry) return false;
        nextTry = GetTickCount64() + 3000;
        // Loaded by name, so nothing here depends on which SDK built it.
        static const HMODULE library = LoadLibraryExW(L"xaudio2_9.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        using Create = HRESULT(WINAPI *)(IXAudio2 **, UINT32, XAUDIO2_PROCESSOR);
        static const auto create = library ? reinterpret_cast<Create>(reinterpret_cast<void *>(GetProcAddress(library, "XAudio2Create"))) : nullptr;
        if (!create || FAILED(create(&engine, 0, XAUDIO2_DEFAULT_PROCESSOR))) { engine = nullptr; return false; }
        failed = false;
        running = true;
        quietFor = 0;
        engine->RegisterForCallbacks(this);
        if (FAILED(engine->CreateMasteringVoice(&master))) { master = nullptr; close(); return false; }
        for (int kind = 0; kind < soundCount; kind++) {
            for (int i = 1; auto c = load(100 + kind * 10 + i, kind); i++) clips.push_back(std::move(c));
        }
        purr = load(PURR, -1);
        return true;
    }

private:
    /// A WAV file in memory.
    struct Wave {
        WAVEFORMATEX format = {};
        const uint8_t *samples = nullptr;
        uint32_t bytes = 0;
        explicit Wave(int id) {
            const Resource r(id);
            if (r.size < 12 || std::memcmp(r.data, "RIFF", 4) != 0) return;
            for (size_t at = 12; at + 8 <= r.size;) {
                uint32_t length;
                std::memcpy(&length, r.data + at + 4, 4);
                if (length > r.size - at - 8) return;
                if (!std::memcmp(r.data + at, "fmt ", 4)) std::memcpy(&format, r.data + at + 8, std::min<size_t>(length, 16));
                if (!std::memcmp(r.data + at, "data", 4)) { samples = r.data + at + 8; bytes = length; }
                at += 8 + length + (length & 1);
            }
        }
        bool valid() const { return format.wFormatTag == WAVE_FORMAT_PCM && samples && bytes; }
    };
    struct Clip { int kind; Wave wave; IXAudio2SourceVoice *voice; };

    IXAudio2 *engine = nullptr;
    IXAudio2MasteringVoice *master = nullptr;
    std::vector<std::unique_ptr<Clip>> clips;
    std::unique_ptr<Clip> purr;
    double purrLevel = 0, quietFor = 0;
    bool running = false;
    ULONGLONG nextTry = 0;
    std::atomic<bool> failed{false};

    std::unique_ptr<Clip> load(int id, int kind) {
        auto c = std::make_unique<Clip>(Clip{kind, Wave(id), nullptr});
        if (!c->wave.valid() || FAILED(engine->CreateSourceVoice(&c->voice, &c->wave.format))) return nullptr;
        return c;
    }
    static bool playing(const Clip &c) {
        XAUDIO2_VOICE_STATE s;
        c.voice->GetState(&s);
        return s.BuffersQueued > 0;
    }
    void begin(Clip &c) {
        if (!running) { engine->StartEngine(); running = true; }
        quietFor = 0;
        stop(c);
        XAUDIO2_BUFFER b = {};
        b.Flags = XAUDIO2_END_OF_STREAM;
        b.AudioBytes = c.wave.bytes;
        b.pAudioData = c.wave.samples;
        if (&c == purr.get()) { b.LoopCount = XAUDIO2_LOOP_INFINITE; c.voice->SetVolume(0); }
        c.voice->SubmitSourceBuffer(&b);
        c.voice->Start();
    }
    static void stop(Clip &c) { c.voice->Stop(); c.voice->FlushSourceBuffers(); }

    void close() {
        for (auto &c : clips) c->voice->DestroyVoice();
        clips.clear();
        if (purr) purr->voice->DestroyVoice();
        purr.reset();
        if (master) master->DestroyVoice();
        master = nullptr;
        if (engine) engine->Release();
        engine = nullptr;
        purrLevel = 0;
        running = false;
    }

    void STDMETHODCALLTYPE OnProcessingPassStart() override {}
    void STDMETHODCALLTYPE OnProcessingPassEnd() override {}
    void STDMETHODCALLTYPE OnCriticalError(HRESULT) override { failed = true; }
};
