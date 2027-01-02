#pragma once
#include <switch.h>
#include <SDL.h>
#include <atomic>
#include <array>
#include <mutex>
#include "TicoLogger.h"

// One producer, no mixer callback. Only the submitting thread talks to audout
// during playback. Menu and state transitions serialize stream changes with it.
class WoPlayAudio {
    static constexpr int rate = 48000;
    static constexpr int framesPerBlock = 960;
    static constexpr int bytesPerBlock = framesPerBlock * 2 * sizeof(int16_t);
    static_assert(bytesPerBlock <= 4096);
    struct Block {
        alignas(4096) int16_t pcm[2048];
        AudioOutBuffer buffer{};
        bool busy = false;
    };
    // Reserve two extra blocks for bursts around pipeline compilation.
    // They are only submitted when the normal queue has filled.
    std::array<Block, 6> blocks{};
    std::mutex mutex;
    SDL_AudioStream *stream = nullptr;
    bool started = false, paused = false;
    std::atomic<bool> fast{false};
    int inputRate = 44100;
    uint64_t released = 0, dropped = 0, submitted = 0, nonSilent = 0;

    void clearStream() {
        if (stream) SDL_AudioStreamClear(stream);
    }
    void reclaim() {
        for (size_t i = 0; i < blocks.size(); ++i) {
            AudioOutBuffer *done = nullptr;
            u32 count = 0;
            const Result rc = audoutGetReleasedAudioOutBuffer(&done, &count);
            if (R_FAILED(rc)) {
                LOG_WARN("CORE", "audout release failed: 0x%x", rc);
                return;
            }
            if (!count || !done) return;
            for (auto &b : blocks) {
                if (&b.buffer == done && b.busy) {
                    b.busy = false;
                    ++released;
                    break;
                }
            }
        }
    }
    void changeRate(int hz) {
        SDL_AudioStream *next = SDL_NewAudioStream(AUDIO_S16SYS, 2, hz, AUDIO_S16SYS, 2, rate);
        if (!next) {
            LOG_ERROR("CORE", "audio resampler: %s", SDL_GetError());
            return;
        }
        if (stream) SDL_FreeAudioStream(stream);
        stream = next;
        inputRate = hz;
    }
public:
    bool Init() {
        changeRate(inputRate);
        if (!stream) return false;
        Result rc = audoutInitialize();
        if (R_SUCCEEDED(rc)) {
            rc = audoutStartAudioOut();
            if (R_SUCCEEDED(rc)) {
                started = true;
                LOG_INFO("CORE", "audout started: %u Hz, %u channels", audoutGetSampleRate(), audoutGetChannelCount());
                return true;
            }
            audoutExit();
        }
        LOG_ERROR("CORE", "audout init failed: 0x%x", rc);
        return false;
    }
    void SetCoreSampleRate(double hz) {
        std::lock_guard<std::mutex> lock(mutex);
        const int value = hz > 0 ? int(hz) : 44100;
        if (value != inputRate) changeRate(value);
    }
    size_t PushSamples(const int16_t *data, size_t frames) {
        std::lock_guard<std::mutex> lock(mutex);
        if (!started || paused || fast || !frames || !data) return frames;
        if (SDL_AudioStreamPut(stream, data, frames * 4) < 0) {
            ++dropped;
            LOG_ERROR("CORE", "audio resample failed: %s", SDL_GetError());
            return frames;
        }
        if (SDL_AudioStreamAvailable(stream) < bytesPerBlock) return frames;
        reclaim();
        for (auto &b : blocks) {
            if (b.busy) continue;
            if (SDL_AudioStreamAvailable(stream) < bytesPerBlock) break;
            const int bytes = SDL_AudioStreamGet(stream, b.pcm, bytesPerBlock);
            if (bytes <= 0) {
                LOG_ERROR("CORE", "audio stream read failed: %s", SDL_GetError());
                clearStream();
                ++dropped;
                break;
            }
            b.buffer = {};
            b.buffer.buffer = b.pcm;
            b.buffer.buffer_size = sizeof(b.pcm);
            b.buffer.data_size = bytes;
            const Result rc = audoutAppendAudioOutBuffer(&b.buffer);
            if (R_FAILED(rc)) {
                ++dropped;
                LOG_WARN("CORE", "audout queue failed: 0x%x", rc);
                break;
            }
            b.busy = true;
            ++submitted;
            for (int i = 0; i < bytes / 2; ++i) {
                if (b.pcm[i]) {
                    ++nonSilent;
                    break;
                }
            }
            if (submitted == 10 || submitted % 250 == 0)
                LOG_INFO("CORE", "audout queued=%llu released=%llu drops=%llu", submitted, released, dropped);
        }
        // Bound latency even if the OS has stopped consuming. Never wait on
        // the audio service while the video thread is waiting for a frame.
        while (SDL_AudioStreamAvailable(stream) >= 2 * bytesPerBlock) {
            // Drop only the oldest excess block, retaining the newest PCM.
            int16_t discard[framesPerBlock * 2];
            if (SDL_AudioStreamGet(stream, discard, bytesPerBlock) <= 0) break;
            if (++dropped == 1 || dropped % 100 == 0)
                LOG_WARN("CORE", "audout backlog: queued=%llu released=%llu drops=%llu", submitted, released, dropped);
        }
        return frames;
    }
    void Flush() { std::lock_guard<std::mutex> lock(mutex); clearStream(); }
    void SetPaused(bool value) {
        std::lock_guard<std::mutex> lock(mutex);
        paused = value;
        if (value) clearStream();
    }
    void SetFastForward(bool value) {
        std::lock_guard<std::mutex> lock(mutex);
        fast = value;
        if (value) clearStream();
    }
    bool IsFastForwarding() const { return fast; }
    uint64_t GetConsumerCalls() { std::lock_guard<std::mutex> lock(mutex); return released; }
    void Shutdown() {
        if (started) {
            reclaim();
            LOG_INFO("CORE", "audout final: queued=%llu released=%llu nonSilent=%llu drops=%llu",
                     submitted, released, nonSilent, dropped);
            audoutStopAudioOut();
            audoutExit();
            started = false;
        }
        if (stream) SDL_FreeAudioStream(stream);
        stream = nullptr;
    }
};

