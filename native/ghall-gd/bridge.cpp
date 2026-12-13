#include "ghall.h"
#include <godot_cpp/classes/audio_frame.hpp>
#include <godot_cpp/classes/audio_stream.hpp>
#include <godot_cpp/classes/audio_stream_playback.hpp>
#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <memory>
#include <string>
#include <vector>
#define WIN32_LEAN_AND_MEAN
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

using namespace godot;
static_assert(sizeof(GhCommand)==64 && sizeof(GhMeter)==112 && sizeof(GhItem)==120);
static_assert(sizeof(GhCue)==32 && sizeof(GhPlayer)==72);
static_assert(sizeof(AudioFrame)==2*sizeof(float) && offsetof(AudioFrame, right)==sizeof(float));
static_assert(std::atomic<bool>::is_always_lock_free);

namespace {
const int module_anchor = 0;
#define GH_FUNCTIONS(X) X(gh_abi_version) X(gh_create) X(gh_prepare) X(gh_error) X(gh_destroy) \
    X(gh_player) X(gh_cue) X(gh_release_frame) X(gh_mode) X(gh_enqueue) X(gh_item) X(gh_model) X(gh_energy) X(gh_read_meter) X(gh_mix) X(gh_frame)

// Keep the library and its opaque Rust allocation alive as long as the mixer
// holds a playback. No PATH lookup and no import library from the other CRT.
struct Session {
    HMODULE dll = nullptr;
    GhHandle *handle = nullptr;
    double rate = 48000;
    std::atomic_flag claimed = ATOMIC_FLAG_INIT;
#define DECLARE(name) decltype(&::name) name = nullptr;
    GH_FUNCTIONS(DECLARE)
#undef DECLARE

    ~Session() {
        if (handle) gh_destroy(handle);
        if (dll) FreeLibrary(dll);
    }

    String open(const String &source, int hz) {
        HMODULE self = nullptr;
        if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
                GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                reinterpret_cast<LPCWSTR>(&module_anchor), &self))
            return "Cannot locate G-Hall bridge";
        std::wstring path(32768, L'\0');
        DWORD n = GetModuleFileNameW(self, path.data(), DWORD(path.size()));
        if (!n || n >= path.size()) return "Cannot resolve G-Hall bridge path";
        path.resize(n);
        path.resize(path.find_last_of(L"\\/")+1);
        path += L"ghall_ffi.dll";
        dll = LoadLibraryExW(path.c_str(), nullptr,
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!dll) return String("ghall_ffi.dll load error ") + String::num_int64(GetLastError());
#define RESOLVE(name) name = reinterpret_cast<decltype(name)>(GetProcAddress(dll, #name)); \
        if (!name) return "Missing export " #name;
        GH_FUNCTIONS(RESOLVE)
#undef RESOLVE
        if (gh_abi_version()!=1) return "Incompatible G-Hall ABI";
        handle = gh_create();
        if (!handle) return "Cannot create G-Hall session";
        CharString bytes = source.utf8();
        if (!gh_prepare(handle, bytes.get_data(), bytes.length(), hz))
            return String::utf8(gh_error(handle));
        GhMeter info{};
        gh_read_meter(handle, &info);
        rate = info.rate;
        return {};
    }
};
#undef GH_FUNCTIONS

Vector3 vec(const double *p) { return Vector3(p[0],p[1],p[2]); }
}

class GHallAudioStreamPlayback : public AudioStreamPlayback {
    GDCLASS(GHallAudioStreamPlayback, AudioStreamPlayback)
    std::atomic<bool> active{false};
    std::atomic_flag mixing = ATOMIC_FLAG_INIT;
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("benchmark_128","blocks"), &GHallAudioStreamPlayback::benchmark_128);
    }
public:
    std::shared_ptr<Session> session;
    ~GHallAudioStreamPlayback() override {
        if (session) session->claimed.clear();
    }
    void _start(double) override { active.store(true); }
    void _stop() override { active.store(false); }
    bool _is_playing() const override { return active.load(); }
    double _get_playback_position() const override {
        return session ? session->gh_frame(session->handle)/session->rate : 0;
    }
    // The Rust converter handles source vs device rates. This stream plays
    // at unity pitch (no speed control). Transport pause lets the FDN decay.
    int32_t _mix(AudioFrame *dst, float, int32_t frames) override {
        if (!dst || frames <= 0) return 0;
        // A manual mix_audio() on a live playback must never concurrently
        // access the Rust mixer. Reject re-entry without spinning or waiting.
        if (!active.load() || !session || mixing.test_and_set(std::memory_order_acquire)) {
            std::fill_n(dst, frames, AudioFrame{});
            return 0;
        }
        int32_t done = 0;
        while (done < frames) {
            const int32_t n = std::min<int32_t>(frames-done, 512);
            if (session->gh_mix(session->handle, dst+done, n) != uint32_t(n)) {
                std::fill_n(dst+done, frames-done, AudioFrame{});
                break;
            }
            done += n;
        }
        mixing.clear(std::memory_order_release);
        return done;
    }

    // Called only on an isolated playback, never on the live player's mixer.
    // Time the exact native callback, excluding GDScript container allocation.
    Dictionary benchmark_128(int blocks) {
        Dictionary result;
        if (!session || !active.load() || blocks < 100 || blocks > 50000) return result;
        using Clock = std::chrono::steady_clock;
        std::vector<double> times(blocks);
        AudioFrame buffer[128];
        double left=0, right=0, side=0;
        int bad=0, clips=0;
        for (int i=-96; i<blocks; ++i) {
            auto before=Clock::now();
            int mixed=_mix(buffer,1.0f,128);
            auto after=Clock::now();
            if (mixed!=128) return result;
            if (i<0) continue;
            times[i]=std::chrono::duration<double,std::milli>(after-before).count();
            for (const auto &f : buffer) {
                if (!std::isfinite(f.left) || !std::isfinite(f.right)) ++bad;
                if (std::abs(f.left)>=1 || std::abs(f.right)>=1) ++clips;
                left+=f.left*f.left;
                right+=f.right*f.right;
                side+=(f.left-f.right)*(f.left-f.right);
            }
        }
        std::sort(times.begin(),times.end());
        result["p99_ms"]=times[(99*blocks-1)/100];
        result["blocks"]=blocks;
        result["peak_time_ms"]=times.back();
        result["rms_l"]=std::sqrt(left/(blocks*128));
        result["rms_r"]=std::sqrt(right/(blocks*128));
        result["side_rms"]=std::sqrt(side/(blocks*128));
        result["non_finite"]=bad;
        result["clipped"]=clips;
        return result;
    }
};

class GHallAudioStream : public AudioStream {
    GDCLASS(GHallAudioStream, AudioStream)
protected:
    static void _bind_methods() {}
public:
    std::shared_ptr<Session> session;
    String _get_stream_name() const override { return "G-Hall"; }
    bool _is_monophonic() const override { return true; }
    double _get_length() const override { return 0.; }
    Ref<AudioStreamPlayback> _instantiate_playback() const override {
        if (!session || session->claimed.test_and_set()) return {};
        Ref<GHallAudioStreamPlayback> voice;
        voice.instantiate();
        voice->session=session;
        return voice;
    }
};

class GHallEngine : public Node {
    GDCLASS(GHallEngine, Node)
    std::shared_ptr<Session> session;
    bool send(GhCommand c) {
        return session && session->gh_enqueue(session->handle,&c);
    }
protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("prepare","source","mix_rate"),&GHallEngine::prepare);
        ClassDB::bind_method(D_METHOD("stream"),&GHallEngine::stream);
        ClassDB::bind_method(D_METHOD("items","kind"),&GHallEngine::items);
        ClassDB::bind_method(D_METHOD("players"),&GHallEngine::players);
        ClassDB::bind_method(D_METHOD("cues","live"),&GHallEngine::cues);
        ClassDB::bind_method(D_METHOD("set_live","live"),&GHallEngine::set_live);
        ClassDB::bind_method(D_METHOD("is_live"),&GHallEngine::is_live);
        ClassDB::bind_method(D_METHOD("meter"),&GHallEngine::meter);
        ClassDB::bind_method(D_METHOD("transport","action","looping"),&GHallEngine::transport);
        ClassDB::bind_method(D_METHOD("select_mic","room","preset"),&GHallEngine::select_mic);
        ClassDB::bind_method(D_METHOD("pose","kind","index","position","angles"),&GHallEngine::pose);
    }
public:
    String prepare(const String &src, int hz) {
        auto candidate=std::make_shared<Session>();
        String msg=candidate->open(src,hz);
        if (msg.is_empty()) session=std::move(candidate);
        return msg;
    }
    Ref<AudioStream> stream() const {
        if (!session) return {};
        Ref<GHallAudioStream> s;
        s.instantiate();
        s->session=session;
        return s;
    }
    Array items(int kind) const {
        Array items;
        if (!session) return items;
        GhItem e{};
        for (uint32_t i=0; session->gh_item(session->handle,kind,i,&e); ++i) {
            Dictionary d;
            d["id"]=String::utf8(e.id);
            d["visual"]=String::utf8(e.visual);
            if (kind==1) {
                const char *family=session->gh_model(session->handle,i);
                if (family) d["model"]=String::utf8(family);
            }
            d["pos"]=vec(e.pos);
            d["rot"]=vec(e.rot);
            items.append(d);
        }
        return items;
    }
    Array players() const {
        Array result;
        GhPlayer p{};
        for (uint32_t i=0; session && session->gh_player(session->handle,i,&p); ++i) {
            Dictionary d;
            d["source"]=p.source;
            d["id"]=String::utf8(p.id);
            d["visual"]=String::utf8(p.visual);
            result.append(d);
        }
        return result;
    }
    Array cues(bool live) const {
        Array result;
        GhCue c{};
        for (uint32_t i=0; session && session->gh_cue(session->handle,live,i,&c); ++i) {
            Dictionary d;
            d["source"]=c.source;
            d["note"]=c.note;
            d["pitch"]=c.pitch;
            d["velocity"]=c.velocity;
            d["frame"]=int64_t(c.frame);
            d["nominal"]=int64_t(c.nominal);
            d["release"]=int64_t(session->gh_release_frame(session->handle,live,c.note));
            result.append(d);
        }
        return result;
    }
    bool set_live(bool live) {return send({5,uint32_t(live),0,0,{},{}});}
    bool is_live() const {return session && session->gh_mode(session->handle);}
    bool transport(int action,bool loop) {return send({0,uint32_t(action),uint32_t(loop),0,{},{}});}
    bool select_mic(int room,int preset) {return send({1,uint32_t(room),uint32_t(preset),0,{},{}});}
    bool pose(int kind,int i,Vector3 pos,Vector3 angles) {
        if (kind<2 || kind>4) return false;
        return send({uint32_t(kind),uint32_t(i),0,0,{pos.x,pos.y,pos.z},{angles.x,angles.y,angles.z}});
    }
    Dictionary meter() const {
        Dictionary d;
        GhMeter m{};
        if (session && session->gh_read_meter(session->handle,&m)) {
            d["frame"]=int64_t(m.frame);
            d["elapsed"]=int64_t(m.elapsed);
            d["rate"]=m.rate;
            d["playing"]=bool(m.playing);
            d["room"]=m.room;
            d["mic"]=m.mic;
            d["listener"]=vec(m.listener);
            d["rotation"]=vec(m.rotation);
            d["peak"]=Vector2(m.peak[0],m.peak[1]);
            d["energy"]=session->gh_energy(session->handle);
            d["rms"]=Vector2(m.rms[0],m.rms[1]);
            d["clipped"]=int64_t(m.clipped);
            d["non_finite"]=int64_t(m.non_finite);
        }
        return d;
    }
};

static void initialize(ModuleInitializationLevel level) {
    if (level!=MODULE_INITIALIZATION_LEVEL_SCENE) return;
    GDREGISTER_CLASS(GHallAudioStreamPlayback);
    GDREGISTER_CLASS(GHallAudioStream);
    GDREGISTER_CLASS(GHallEngine);
}
static void terminate_module(ModuleInitializationLevel) {}

extern "C" GDExtensionBool GDE_EXPORT ghall_init(GDExtensionInterfaceGetProcAddress get_proc,
    GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(get_proc,lib,init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate_module);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
