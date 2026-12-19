#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <intrin.h>
#include <atomic>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>

namespace {

constexpr double kPi = 3.14159265358979323846;
constexpr int kMaxChannels = 8;
constexpr int kRingSize = 16384; // power of 2 (~341ms @ 48kHz)
constexpr int kRingMask = kRingSize - 1;
constexpr int kWindowFrames = 2048; // ~42.7ms @ 48kHz
constexpr float kBaseDelay = 64.0f;
constexpr int kSeekRange = 256;
constexpr size_t kPathCap = 1024;

// Verified RVAs for PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe (UE 5.8.4 CL-58902052)
constexpr uintptr_t kPresetVtableRVA = 0x7361580;
constexpr int kPresetCreateNewEffectIdx = 88;
constexpr uintptr_t kCreateNewEffectRVA = 0x3cb60e0;

constexpr uintptr_t kEqVtableRVA = 0x7361530;
constexpr int kEqOnProcessAudioIdx = 7;
constexpr uintptr_t kOnProcessAudioRVA = 0x3cc01c0;
constexpr int kEqInitIdx = 9;
constexpr uintptr_t kEqInitRVA = 0x3cbc700;

constexpr uint8_t kSigCreateNewEffect[16] = {
    0x48, 0x89, 0x5C, 0x24, 0x08, 0x57, 0x48, 0x83,
    0xEC, 0x20, 0xB9, 0x20, 0x01, 0x00, 0x00, 0xE8
};
constexpr uint8_t kSigOnProcessAudio[16] = {
    0x48, 0x89, 0x54, 0x24, 0x10, 0x53, 0x56, 0x57,
    0x48, 0x83, 0xEC, 0x60, 0x48, 0x8B, 0xF2, 0x49
};
constexpr uint8_t kSigEqInit[16] = {
    0x48, 0x89, 0x5C, 0x24, 0x08, 0x48, 0x89, 0x6C,
    0x24, 0x10, 0x48, 0x89, 0x74, 0x24, 0x18, 0x57
};

constexpr uintptr_t kClampPitchRVA = 0x2557980;
constexpr uint8_t kSigClampPitch[21] = {
    0xF3, 0x0F, 0x10, 0x81, 0x78, 0x0A, 0x00, 0x00,
    0xF3, 0x0F, 0x5D, 0xC1,
    0xF3, 0x0F, 0x5F, 0x81, 0x74, 0x0A, 0x00, 0x00,
    0xC3
};

struct FAlignedFloatBuffer {
    float* Data;
    int32_t Num;
    int32_t Max;
};

using FnCreateNewEffect = void*(__fastcall*)(void* This);
using FnEqInit = void(__fastcall*)(void* This, const void* InitData);
using FnOnProcessAudio = void(__fastcall*)(void* This, const void* InData, void* OutData);

std::atomic<FnCreateNewEffect> g_orig_create{ nullptr };
std::atomic<FnEqInit> g_orig_init{ nullptr };
std::atomic<FnOnProcessAudio> g_orig_process{ nullptr };

uintptr_t* g_preset_slot = nullptr;
uintptr_t* g_eq_proc_slot = nullptr;
uintptr_t* g_eq_init_slot = nullptr;
uint8_t* g_clamp_pitch_addr = nullptr;
alignas(16) uint8_t g_orig_clamp16[16] = {};
bool g_clamp_patched = false;
std::atomic<uint64_t> g_clamp_calls{ 0 };
std::atomic<float> g_max_pitch_override{ 4.0f };

std::atomic<bool> g_hooks_installed{ false };
std::atomic<bool> g_debug_log{ false };
std::atomic<void*> g_active_this{ nullptr };
std::atomic<float> g_speed_ratio{ 1.0f };
std::atomic<int> g_log_count{ 0 };
std::atomic<float> g_sample_rate{ 48000.0f };
std::atomic<uint64_t> g_processed_blocks{ 0 };
std::atomic<uint64_t> g_total_proc_calls{ 0 };
std::atomic<uint64_t> g_target_calls_1x{ 0 };
std::atomic<uint64_t> g_target_skip_buf{ 0 };
std::atomic_flag g_shifter_busy = ATOMIC_FLAG_INIT;

HMODULE g_self_module = nullptr;
wchar_t g_log_path[kPathCap] = {};
wchar_t g_flag_path[kPathCap] = {};
wchar_t g_config_path[kPathCap] = {};
CRITICAL_SECTION g_log_cs;
bool g_cs_inited = false;

void InitPaths() {
    if (!g_self_module) return;
    wchar_t buf[kPathCap] = {};
    DWORD n = GetModuleFileNameW(g_self_module, buf, (DWORD)kPathCap);
    if (n == 0 || n >= kPathCap) return;
    wchar_t* slash = wcsrchr(buf, L'\\');
    if (!slash) return;
    *(slash + 1) = L'\0';
    _snwprintf_s(g_log_path, kPathCap, _TRUNCATE, L"%sdsp.log", buf);
    _snwprintf_s(g_flag_path, kPathCap, _TRUNCATE, L"%sdsp_ready.flag", buf);
    _snwprintf_s(g_config_path, kPathCap, _TRUNCATE, L"%sconfig.ini", buf);
}

void LoadDebugLogSetting() {
    bool enabled = false;
    if (g_config_path[0] != L'\0') {
        FILE* f = nullptr;
        if (_wfopen_s(&f, g_config_path, L"r") == 0 && f) {
            char line[256] = {};
            while (fgets(line, sizeof(line), f)) {
                char* p = line;
                while (*p == ' ' || *p == '\t') ++p;
                if (_strnicmp(p, "DebugLog", 8) == 0) {
                    p += 8;
                    while (*p == ' ' || *p == '\t') ++p;
                    if (*p == '=') {
                        ++p;
                        while (*p == ' ' || *p == '\t') ++p;
                        if (_strnicmp(p, "true", 4) == 0 || *p == '1' || _strnicmp(p, "yes", 3) == 0) {
                            enabled = true;
                        } else {
                            enabled = false;
                        }
                    }
                }
            }
            fclose(f);
        }
    }
    g_debug_log.store(enabled, std::memory_order_relaxed);
}

void WriteFlag(const char* val) {
    if (g_flag_path[0] == L'\0') return;
    HANDLE h = CreateFileW(g_flag_path, GENERIC_WRITE, FILE_SHARE_READ, nullptr,
        CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h != INVALID_HANDLE_VALUE) {
        DWORD written = 0;
        WriteFile(h, val, (DWORD)strlen(val), &written, nullptr);
        CloseHandle(h);
    }
}

void LogLineV(const char* fmt, va_list ap) {
    if (!g_cs_inited || g_log_path[0] == L'\0') return;
    EnterCriticalSection(&g_log_cs);
    FILE* f = nullptr;
    if (_wfopen_s(&f, g_log_path, L"a") == 0 && f) {
        vfprintf(f, fmt, ap);
        fprintf(f, "\n");
        fflush(f);
        fclose(f);
    }
    LeaveCriticalSection(&g_log_cs);
}

void LogLineAlways(const char* fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    LogLineV(fmt, ap);
    va_end(ap);
}

void LogLine(const char* fmt, ...) {
    if (!g_debug_log.load(std::memory_order_relaxed)) return;
    va_list ap;
    va_start(ap, fmt);
    LogLineV(fmt, ap);
    va_end(ap);
}

bool GetModuleImageSize(uintptr_t base, size_t* out_size) {
    if (!base || !out_size) return false;
    MEMORY_BASIC_INFORMATION mbi = {};
    if (VirtualQuery((LPCVOID)base, &mbi, sizeof(mbi)) != sizeof(mbi)) return false;
    if (mbi.State != MEM_COMMIT || (mbi.Protect & (PAGE_NOACCESS | PAGE_GUARD))) return false;
    const auto* dos = (const IMAGE_DOS_HEADER*)base;
    if (dos->e_magic != IMAGE_DOS_SIGNATURE) return false;
    if (dos->e_lfanew <= 0 || dos->e_lfanew > 0x10000) return false;
    const auto* nt = (const IMAGE_NT_HEADERS64*)(base + (uintptr_t)dos->e_lfanew);
    if (nt->Signature != IMAGE_NT_SIGNATURE) return false;
    if (nt->OptionalHeader.Magic != IMAGE_NT_OPTIONAL_HDR64_MAGIC) return false;
    *out_size = nt->OptionalHeader.SizeOfImage;
    return *out_size > 0;
}

bool IsReadableRange(uintptr_t base, size_t image_size, uintptr_t rva, size_t len) {
    if (len == 0 || rva > image_size || len > image_size - rva) return false;
    uintptr_t addr = base + rva;
    uintptr_t end = addr + len;
    while (addr < end) {
        MEMORY_BASIC_INFORMATION mbi = {};
        if (VirtualQuery((LPCVOID)addr, &mbi, sizeof(mbi)) != sizeof(mbi)) return false;
        if (mbi.State != MEM_COMMIT) return false;
        DWORD prot = mbi.Protect;
        if (prot & (PAGE_NOACCESS | PAGE_GUARD)) return false;
        DWORD base_prot = prot & 0xFF;
        bool readable = (base_prot == PAGE_READONLY ||
            base_prot == PAGE_READWRITE ||
            base_prot == PAGE_WRITECOPY ||
            base_prot == PAGE_EXECUTE_READ ||
            base_prot == PAGE_EXECUTE_READWRITE ||
            base_prot == PAGE_EXECUTE_WRITECOPY);
        if (!readable) return false;
        uintptr_t region_end = (uintptr_t)mbi.BaseAddress + mbi.RegionSize;
        if (region_end <= addr) return false;
        addr = region_end;
    }
    return true;
}

bool PatchSlot(uintptr_t* slot, uintptr_t new_val, uintptr_t* out_old) {
    DWORD old_prot = 0;
    if (!VirtualProtect(slot, sizeof(uintptr_t), PAGE_READWRITE, &old_prot)) {
        return false;
    }
    uintptr_t prev = (uintptr_t)_InterlockedExchange64((volatile long long*)slot, (long long)new_val);
    if (out_old) *out_old = prev;
    DWORD dummy = 0;
    VirtualProtect(slot, sizeof(uintptr_t), old_prot, &dummy);
    FlushInstructionCache(GetCurrentProcess(), slot, sizeof(uintptr_t));
    return true;
}

bool AtomicPatch16(void* addr, const uint8_t new16[16]) {
    if (((uintptr_t)addr & 15) != 0) {
        return false;
    }
    DWORD old_prot = 0;
    if (!VirtualProtect(addr, 16, PAGE_EXECUTE_READWRITE, &old_prot)) {
        return false;
    }
    alignas(16) long long expected[2] = {};
    memcpy(expected, addr, 16);
    long long desired[2] = {};
    memcpy(desired, new16, 16);
    bool ok = false;
    for (int tries = 0; tries < 4; ++tries) {
        if (_InterlockedCompareExchange128((volatile long long*)addr, desired[1], desired[0], expected)) {
            ok = true;
            break;
        }
    }
    DWORD dummy = 0;
    VirtualProtect(addr, 16, old_prot, &dummy);
    FlushInstructionCache(GetCurrentProcess(), addr, 16);
    return ok;
}

// Replaces FAudioDevice::ClampPitch (21 bytes) in memory to lift the 2.0f pitch ceiling up to 4.0f.
float __fastcall Hook_ClampPitch(void* AudioDevice, float InPitch) {
    if (std::isnan(InPitch)) return 1.0f;
    float min_p = 0.4f;
    float max_p = g_max_pitch_override.load(std::memory_order_relaxed);
    if (AudioDevice) {
        float dev_min = *(const float*)((const uint8_t*)AudioDevice + 0xA74);
        float dev_max = *(const float*)((const uint8_t*)AudioDevice + 0xA78);
        if (std::isfinite(dev_min) && dev_min > 0.0f && dev_min < 1.0f) min_p = dev_min;
        if (std::isfinite(dev_max) && dev_max > max_p) max_p = dev_max;
    }
    if (InPitch > 2.01f && g_clamp_calls.fetch_add(1, std::memory_order_relaxed) < 8) {
        LogLine("ClampPitch lifted: in=%.2f -> max=%.2f", InPitch, max_p);
    }
    if (InPitch < min_p) return min_p;
    if (InPitch > max_p) return max_p;
    return InPitch;
}

// Dual-head Hann cross-faded WSOLA pitch shifter (zero heap allocations in audio callback)
struct PitchShifter {
    float ring[kMaxChannels][kRingSize] = {};
    int write_pos = 0;
    bool active = false;
    float phase_a = 0.0f;
    float delay_a = kBaseDelay;
    float delay_b = kBaseDelay + 256.0f;

    void Reset() {
        memset(ring, 0, sizeof(ring));
        write_pos = 0;
        phase_a = 0.0f;
        delay_a = kBaseDelay;
        delay_b = kBaseDelay + 256.0f;
        active = false;
    }

    inline float SampleHermite(int ch, float read_idx) const {
        float fl = std::floor(read_idx);
        int i1 = ((int)fl) & kRingMask;
        float t = read_idx - fl;
        int i0 = (i1 - 1) & kRingMask;
        int i2 = (i1 + 1) & kRingMask;
        int i3 = (i1 + 2) & kRingMask;
        float y0 = ring[ch][i0];
        float y1 = ring[ch][i1];
        float y2 = ring[ch][i2];
        float y3 = ring[ch][i3];
        float c0 = y1;
        float c1 = 0.5f * (y2 - y0);
        float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
        float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
        return ((c3 * t + c2) * t + c1) * t + c0;
    }

    float ChooseAlignedDelay(int /*num_channels*/, float other_delay, float target_delay) const {
        constexpr int ref_ch = 0;
        constexpr int kCorrLen = 128;
        float best_score = -1e30f;
        float best_delay = target_delay;

        // Search small neighborhood around target_delay to match waveform phase of the other head.
        int max_d = kRingSize - kWindowFrames - 64;
        for (int off = 0; off <= kSeekRange; off += 4) {
            float cand = target_delay + (float)off;
            if (cand >= max_d) break;
            float num = 0.0f;
            float ea = 0.0f;
            float eb = 0.0f;
            int base_other = write_pos - (int)other_delay;
            int base_cand = write_pos - (int)cand;
            for (int k = 0; k < kCorrLen; k += 2) {
                float s_other = ring[ref_ch][(base_other - k) & kRingMask];
                float s_cand = ring[ref_ch][(base_cand - k) & kRingMask];
                num += s_other * s_cand;
                ea += s_other * s_other;
                eb += s_cand * s_cand;
            }
            float denom = std::sqrt(ea * eb) + 1e-6f;
            float score = num / denom;
            if (std::isfinite(score) && score > best_score) {
                best_score = score;
                best_delay = cand;
            }
        }
        return best_delay;
    }

    void Process(const float* in_buf, float* out_buf, int num_frames, int num_channels, float speed_ratio) {
        if (!in_buf || !out_buf || num_frames <= 0 || num_channels < 1 || num_channels > kMaxChannels) {
            return;
        }
        if (!std::isfinite(speed_ratio) || speed_ratio <= 1.01f) {
            return;
        }
        if (speed_ratio > 4.0f) speed_ratio = 4.0f;

        const float pitch_factor = 1.0f / speed_ratio; // e.g., 2.0x speed -> 0.5x pitch to restore original frequency
        const float delay_step = 1.0f - pitch_factor;  // positive because read head advances slower than write head
        const float phase_step = 1.0f / (float)kWindowFrames;
        const float max_safe_delay = (float)(kRingSize - 512);

        if (!active) {
            Reset();
            active = true;
        }

        for (int n = 0; n < num_frames; ++n) {
            const int in_off = n * num_channels;
            for (int ch = 0; ch < num_channels; ++ch) {
                float s = in_buf[in_off + ch];
                ring[ch][write_pos] = std::isfinite(s) ? s : 0.0f;
            }

            float prev_a = phase_a;
            float prev_b = prev_a + 0.5f;
            if (prev_b >= 1.0f) prev_b -= 1.0f;

            // Advance Hann crossfade phases
            phase_a += phase_step;
            if (phase_a >= 1.0f) {
                phase_a -= 1.0f;
                // Head A is at zero weight (sin^2(0) == 0); safely re-anchor near write head with phase alignment.
                delay_a = ChooseAlignedDelay(num_channels, delay_b, kBaseDelay);
            }
            float phase_b = phase_a + 0.5f;
            if (phase_b >= 1.0f) phase_b -= 1.0f;
            if (prev_b > phase_b) {
                // Head B crossed zero weight; safely re-anchor near write head.
                delay_b = ChooseAlignedDelay(num_channels, delay_a, kBaseDelay);
            }

            if (!std::isfinite(delay_a) || delay_a < 2.0f || delay_a > max_safe_delay) delay_a = kBaseDelay;
            if (!std::isfinite(delay_b) || delay_b < 2.0f || delay_b > max_safe_delay) delay_b = kBaseDelay;

            float sa = std::sin((float)kPi * phase_a);
            float w_a = sa * sa;
            float w_b = 1.0f - w_a;

            float read_a = (float)write_pos - delay_a;
            float read_b = (float)write_pos - delay_b;

            for (int ch = 0; ch < num_channels; ++ch) {
                float va = SampleHermite(ch, read_a);
                float vb = SampleHermite(ch, read_b);
                float out_v = w_a * va + w_b * vb;
                out_buf[in_off + ch] = std::isfinite(out_v) ? out_v : 0.0f;
            }

            delay_a += delay_step;
            delay_b += delay_step;
            write_pos = (write_pos + 1) & kRingMask;
        }
    }
};

PitchShifter g_shifter;

void* __fastcall Hook_CreateNewEffect(void* This) {
    FnCreateNewEffect orig = g_orig_create.load(std::memory_order_acquire);
    void* res = orig ? orig(This) : nullptr;
    LogLine("CreateNewEffect called: instance=%p preset=%p", res, This);
    return res;
}

void __fastcall Hook_EqInit(void* This, const void* InitData) {
    if (InitData) {
        float sr = *(const float*)((const uint8_t*)InitData + 0x10);
        if (std::isfinite(sr) && sr >= 8000.0f && sr <= 192000.0f) {
            g_sample_rate.store(sr, std::memory_order_relaxed);
        }
        LogLine("EQ::Init instance=%p sample_rate=%.1f", This, sr);
    }
    FnEqInit orig = g_orig_init.load(std::memory_order_acquire);
    if (orig) orig(This, InitData);
}

void __fastcall Hook_OnProcessAudio(void* This, const void* InData, void* OutData) {
    // Always run native UE5 SubmixEQ processing first so vanilla EQ behavior stays intact
    // and persistent MasterEQEffectPreset survives every OpenLevel / map transition.
    FnOnProcessAudio orig = g_orig_process.load(std::memory_order_acquire);
    if (orig) orig(This, InData, OutData);

    const uint64_t total = g_total_proc_calls.fetch_add(1, std::memory_order_relaxed) + 1;
    if (!InData || !OutData) return;

    // Non-blocking guard: never block the realtime audio thread, but protect g_shifter against concurrent EQ instances.
    if (g_shifter_busy.test_and_set(std::memory_order_acquire)) {
        g_target_skip_buf.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    struct BusyGuard {
        ~BusyGuard() { g_shifter_busy.clear(std::memory_order_release); }
    } busy_guard;

    void* prev_this = g_active_this.load(std::memory_order_relaxed);
    if (prev_this != This) {
        g_active_this.store(This, std::memory_order_relaxed);
        g_shifter.Reset();
        LogLine("Active FSubmixEffectSubmixEQ switched: %p -> %p (total=%llu)", prev_this, This, (unsigned long long)total);
    }

    const float speed = g_speed_ratio.load(std::memory_order_relaxed);
    FAlignedFloatBuffer* out_buf = *(FAlignedFloatBuffer**)OutData;
    const FAlignedFloatBuffer* in_buf = *(const FAlignedFloatBuffer* const*)((const uint8_t*)InData + 0x20);

    int cnt = g_log_count.load(std::memory_order_relaxed);
    if (cnt < 6 && g_debug_log.load(std::memory_order_relaxed) && g_log_count.compare_exchange_strong(cnt, cnt + 1)) {
        float in_rms = 0.0f;
        if (in_buf && in_buf->Data && in_buf->Num > 0) {
            double s = 0.0;
            for (int i = 0; i < in_buf->Num; ++i) s += (double)in_buf->Data[i] * in_buf->Data[i];
            in_rms = (float)std::sqrt(s / in_buf->Num);
        }
        LogLine("ProcessAudio[%d] this=%p inNum=%d inRms=%.5f outNum=%d speed=%.2f",
            cnt, This, in_buf ? in_buf->Num : -1, in_rms, out_buf ? out_buf->Num : -1, speed);
    }

    if (!std::isfinite(speed) || speed <= 1.01f) {
        g_target_calls_1x.fetch_add(1, std::memory_order_relaxed);
        g_shifter.active = false;
        return;
    }

    if (!out_buf || !out_buf->Data || out_buf->Num <= 0) {
        g_target_skip_buf.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    // Verified from live ProcessAudio dump: InData+0x08=NumFrames(1024), +0x0C=NumChannels(2), +0x10=NumDeviceChannels(2)
    int32_t num_channels = *(const int32_t*)((const uint8_t*)InData + 0x0C);
    if (num_channels < 1 || num_channels > kMaxChannels) {
        g_target_skip_buf.fetch_add(1, std::memory_order_relaxed);
        return;
    }
    int32_t num_samples = out_buf->Num;
    int32_t num_frames = num_samples / num_channels;
    if (num_frames <= 0) {
        g_target_skip_buf.fetch_add(1, std::memory_order_relaxed);
        return;
    }

    double si = 0.0;
    const uint64_t next_blk = g_processed_blocks.load(std::memory_order_relaxed) + 1;
    const bool log_blk = g_debug_log.load(std::memory_order_relaxed) && (next_blk == 1 || next_blk == 20 || next_blk == 200);
    const int32_t active_samples = num_frames * num_channels;
    if (log_blk) {
        for (int i = 0; i < active_samples; ++i) si += (double)out_buf->Data[i] * out_buf->Data[i];
    }

    // In-place WSOLA is aliasing-safe: each sample n is copied into ring[] before out_buf[n] is written.
    g_shifter.Process(out_buf->Data, out_buf->Data, num_frames, num_channels, speed);

    uint64_t blk = g_processed_blocks.fetch_add(1, std::memory_order_relaxed) + 1;
    if (log_blk && (blk == 1 || blk == 20 || blk == 200)) {
        double so = 0.0;
        int bad = 0;
        for (int i = 0; i < active_samples; ++i) {
            float v = out_buf->Data[i];
            if (!std::isfinite(v)) bad++;
            else so += (double)v * v;
        }
        LogLine("DSP Active block=%llu this=%p ch=%d frames=%d speed=%.2f in_rms=%.5f out_rms=%.5f non_finite=%d",
            (unsigned long long)blk, This, num_channels, num_frames, speed,
            (float)std::sqrt(si / active_samples),
            (float)std::sqrt(so / active_samples), bad);
    }
}

void SetSpeed(float spd) {
    if (!std::isfinite(spd) || spd < 1.0f) spd = 1.0f;
    if (spd > 4.0f) spd = 4.0f;
    float prev = g_speed_ratio.exchange(spd, std::memory_order_relaxed);
    if (std::fabs(prev - spd) > 0.01f) {
        LogLine("DSP speed ratio: %.2f -> %.2f (proc=%llu total=%llu c1x=%llu skip=%llu this=%p)",
            prev, spd,
            (unsigned long long)g_processed_blocks.load(),
            (unsigned long long)g_total_proc_calls.load(),
            (unsigned long long)g_target_calls_1x.load(),
            (unsigned long long)g_target_skip_buf.load(),
            g_active_this.load());
    }
}

} // namespace

#ifndef SPEEDPITCH_UNIT_TEST

extern "C" __declspec(dllexport) int __cdecl dsp_shutdown(void*);

BOOL APIENTRY DllMain(HMODULE hModule, DWORD reason, LPVOID lpvReserved) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_self_module = hModule;
        DisableThreadLibraryCalls(hModule);
        InitializeCriticalSection(&g_log_cs);
        g_cs_inited = true;
        InitPaths();
    } else if (reason == DLL_PROCESS_DETACH) {
        if (lpvReserved == nullptr) {
            dsp_shutdown(nullptr);
            if (g_cs_inited) {
                DeleteCriticalSection(&g_log_cs);
                g_cs_inited = false;
            }
        }
    }
    return TRUE;
}

extern "C" {

__declspec(dllexport) int __cdecl dsp_init(void*) {
    if (g_hooks_installed.load(std::memory_order_acquire)) return 0;

    LoadDebugLogSetting();
    if (g_debug_log.load(std::memory_order_relaxed) && g_log_path[0] != L'\0') {
        FILE* f = nullptr;
        if (_wfopen_s(&f, g_log_path, L"w") == 0 && f) {
            fprintf(f, "=== SpeedPitchDSP Log ===\n");
            fclose(f);
        }
    }
    WriteFlag("0");

    uintptr_t base = (uintptr_t)GetModuleHandleW(nullptr);
    size_t image_size = 0;
    if (!GetModuleImageSize(base, &image_size)) {
        LogLineAlways("ABORT: failed to inspect host PE image header! base=%p", (void*)base);
        WriteFlag("0");
        return 0;
    }

    const uintptr_t preset_slot_rva = kPresetVtableRVA + kPresetCreateNewEffectIdx * sizeof(uintptr_t);
    const uintptr_t eq_proc_slot_rva = kEqVtableRVA + kEqOnProcessAudioIdx * sizeof(uintptr_t);
    const uintptr_t eq_init_slot_rva = kEqVtableRVA + kEqInitIdx * sizeof(uintptr_t);

    if (!IsReadableRange(base, image_size, kCreateNewEffectRVA, sizeof(kSigCreateNewEffect)) ||
        !IsReadableRange(base, image_size, kOnProcessAudioRVA, sizeof(kSigOnProcessAudio)) ||
        !IsReadableRange(base, image_size, kEqInitRVA, sizeof(kSigEqInit)) ||
        !IsReadableRange(base, image_size, preset_slot_rva, sizeof(uintptr_t)) ||
        !IsReadableRange(base, image_size, eq_proc_slot_rva, sizeof(uintptr_t)) ||
        !IsReadableRange(base, image_size, eq_init_slot_rva, sizeof(uintptr_t))) {
        LogLineAlways("ABORT: RVA out of image bounds (game version changed? image_size=0x%zx)", image_size);
        WriteFlag("0");
        return 0;
    }

    const uint8_t* fn_create = (const uint8_t*)(base + kCreateNewEffectRVA);
    const uint8_t* fn_proc = (const uint8_t*)(base + kOnProcessAudioRVA);
    const uint8_t* fn_init = (const uint8_t*)(base + kEqInitRVA);

    if (memcmp(fn_create, kSigCreateNewEffect, sizeof(kSigCreateNewEffect)) != 0 ||
        memcmp(fn_proc, kSigOnProcessAudio, sizeof(kSigOnProcessAudio)) != 0 ||
        memcmp(fn_init, kSigEqInit, sizeof(kSigEqInit)) != 0) {
        LogLineAlways("ABORT: prologue signature mismatch! base=%p", (void*)base);
        WriteFlag("0");
        return 0;
    }

    g_preset_slot = (uintptr_t*)(base + preset_slot_rva);
    g_eq_proc_slot = (uintptr_t*)(base + eq_proc_slot_rva);
    g_eq_init_slot = (uintptr_t*)(base + eq_init_slot_rva);

    if (*g_preset_slot != (uintptr_t)fn_create ||
        *g_eq_proc_slot != (uintptr_t)fn_proc ||
        *g_eq_init_slot != (uintptr_t)fn_init) {
        LogLineAlways("ABORT: vtable entry mismatch! preset=%p proc=%p init=%p",
            (void*)*g_preset_slot, (void*)*g_eq_proc_slot, (void*)*g_eq_init_slot);
        WriteFlag("0");
        return 0;
    }

    // Publish original pointers BEFORE patching vtables so the realtime audio thread never observes nullptr.
    g_orig_create.store((FnCreateNewEffect)fn_create, std::memory_order_release);
    g_orig_init.store((FnEqInit)fn_init, std::memory_order_release);
    g_orig_process.store((FnOnProcessAudio)fn_proc, std::memory_order_release);

    uintptr_t old_create = 0, old_init = 0, old_proc = 0;
    if (!PatchSlot(g_preset_slot, (uintptr_t)&Hook_CreateNewEffect, &old_create)) {
        LogLineAlways("ABORT: VirtualProtect failed on preset vtable slot");
        WriteFlag("0");
        return 0;
    }
    if (!PatchSlot(g_eq_init_slot, (uintptr_t)&Hook_EqInit, &old_init)) {
        PatchSlot(g_preset_slot, old_create, nullptr);
        LogLineAlways("ABORT: VirtualProtect failed on eq_init vtable slot");
        WriteFlag("0");
        return 0;
    }
    if (!PatchSlot(g_eq_proc_slot, (uintptr_t)&Hook_OnProcessAudio, &old_proc)) {
        PatchSlot(g_eq_init_slot, old_init, nullptr);
        PatchSlot(g_preset_slot, old_create, nullptr);
        LogLineAlways("ABORT: VirtualProtect failed on eq_proc vtable slot");
        WriteFlag("0");
        return 0;
    }

    // Optional runtime lift for FAudioDevice::ClampPitch (0x2557980, 16-byte aligned, 21 bytes, [0.4f, 2.0f] -> [0.4f, 4.0f]).
    if (IsReadableRange(base, image_size, kClampPitchRVA, sizeof(kSigClampPitch))) {
        g_clamp_pitch_addr = (uint8_t*)(base + kClampPitchRVA);
        if (memcmp(g_clamp_pitch_addr, kSigClampPitch, sizeof(kSigClampPitch)) == 0) {
            memcpy(g_orig_clamp16, g_clamp_pitch_addr, 16);
            alignas(16) uint8_t jmp16[16] = {};
            memcpy(jmp16, g_orig_clamp16, 16);
            jmp16[0] = 0xFF;
            jmp16[1] = 0x25;
            jmp16[2] = 0x00;
            jmp16[3] = 0x00;
            jmp16[4] = 0x00;
            jmp16[5] = 0x00;
            uintptr_t dst = (uintptr_t)&Hook_ClampPitch;
            memcpy(jmp16 + 6, &dst, sizeof(dst));
            if (AtomicPatch16(g_clamp_pitch_addr, jmp16)) {
                g_clamp_patched = true;
                LogLine("ClampPitch lifted atomically (CMPXCHG16B): %p -> 4.0f max", g_clamp_pitch_addr);
            } else {
                LogLineAlways("WARN: AtomicPatch16 failed on ClampPitch (max pitch remains 2.0f)");
            }
        } else {
            LogLineAlways("WARN: ClampPitch signature mismatch (max pitch remains 2.0f)");
        }
    } else {
        LogLineAlways("WARN: ClampPitch RVA out of bounds (max pitch remains 2.0f)");
    }

    g_hooks_installed.store(true, std::memory_order_release);
    WriteFlag(g_clamp_patched ? "2" : "1");
    LogLine("Hooks installed OK (native MasterEQ mode, pitch4x=%d)! base=%p create=%p init=%p proc=%p",
        g_clamp_patched ? 1 : 0, (void*)base, (void*)old_create, (void*)old_init, (void*)old_proc);
    return 0;
}

__declspec(dllexport) int __cdecl dsp_capture_next(void*) {
    // Kept as a no-op export for ABI compatibility; native MasterEQ is hooked unconditionally.
    return 0;
}

__declspec(dllexport) int __cdecl dsp_set_10(void*) { SetSpeed(1.0f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_15(void*) { SetSpeed(1.5f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_20(void*) { SetSpeed(2.0f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_25(void*) { SetSpeed(2.5f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_30(void*) { SetSpeed(3.0f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_35(void*) { SetSpeed(3.5f); return 0; }
__declspec(dllexport) int __cdecl dsp_set_40(void*) { SetSpeed(4.0f); return 0; }

__declspec(dllexport) int __cdecl dsp_shutdown(void*) {
    if (!g_hooks_installed.exchange(false, std::memory_order_acq_rel)) return 0;
    FnCreateNewEffect orig_c = g_orig_create.load(std::memory_order_acquire);
    FnEqInit orig_i = g_orig_init.load(std::memory_order_acquire);
    FnOnProcessAudio orig_p = g_orig_process.load(std::memory_order_acquire);
    if (g_preset_slot && orig_c) PatchSlot(g_preset_slot, (uintptr_t)orig_c, nullptr);
    if (g_eq_init_slot && orig_i) PatchSlot(g_eq_init_slot, (uintptr_t)orig_i, nullptr);
    if (g_eq_proc_slot && orig_p) PatchSlot(g_eq_proc_slot, (uintptr_t)orig_p, nullptr);
    if (g_clamp_patched && g_clamp_pitch_addr) {
        AtomicPatch16(g_clamp_pitch_addr, g_orig_clamp16);
        g_clamp_patched = false;
    }
    g_active_this.store(nullptr, std::memory_order_relaxed);
    WriteFlag("0");
    LogLine("Hooks removed cleanly");
    return 0;
}

} // extern "C"

#endif // SPEEDPITCH_UNIT_TEST
