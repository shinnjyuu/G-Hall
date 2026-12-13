#pragma once
#include <stdint.h>

// ghall-ffi ABI 1, Windows x64. All strings are UTF-8. No allocation is
// transferred across the DLL boundary. IDs and visual aliases are NUL terminated.
typedef struct GhHandle GhHandle;
typedef struct {
    uint32_t kind, index, value, reserved;
    double pos[3], rot[3];
} GhCommand;
typedef struct {
    uint64_t frame, elapsed, non_finite, clipped;
    double listener[3], rotation[3];
    float peak[2], rms[2];
    uint32_t rate, room;
    int32_t mic; // -1: camera
    uint32_t playing;
} GhMeter;
typedef struct {
    double pos[3], rot[3]; // room position holds dimensions
    char id[33], visual[33];
} GhItem;
typedef struct {
    uint32_t source;
    char id[33], visual[33];
} GhPlayer;
typedef struct {
    uint64_t frame, nominal;
    uint32_t source, pitch;
    float velocity;
    uint32_t note;
} GhCue;

#ifdef __cplusplus
extern "C" {
#endif
uint32_t gh_abi_version(void);
GhHandle *gh_create(void);
// Prepare/destroy exclusively, before connecting/after disconnecting playback.
uint32_t gh_prepare(GhHandle *, const char *source, uint32_t bytes, uint32_t mix_rate);
const char *gh_error(const GhHandle *);
void gh_destroy(GhHandle *);
// One control thread. kind 0 transport (index pause/play/restart, value loop),
// 1 select (room, mic), 2 follow (room), 3 instrument pose, 4 mic pose,
// 5 performance (index 0 Lab, 1 Live, value 0).
// Returns 0 on invalid command or full queue. Pose angles are in degrees.
uint32_t gh_enqueue(const GhHandle *, const GhCommand *);
uint32_t gh_item(const GhHandle *, uint32_t kind, uint32_t index, GhItem *); // 0 room, 1 inst, 2 mic, 3 conductor
const char *gh_model(const GhHandle *, uint32_t index); // borrowed until prepare/destroy
uint32_t gh_player(const GhHandle *, uint32_t index, GhPlayer *);
uint32_t gh_cue(const GhHandle *, uint32_t mode, uint32_t index, GhCue *);
uint64_t gh_release_frame(const GhHandle *, uint32_t mode, uint32_t note);
uint32_t gh_mode(const GhHandle *);
float gh_energy(const GhHandle *);
uint32_t gh_read_meter(const GhHandle *, GhMeter *);
// Single audio consumer. output points to frames interleaved pairs of float32.
uint32_t gh_mix(const GhHandle *, void *output, uint32_t frames);
uint64_t gh_frame(const GhHandle *);
#ifdef __cplusplus
}
#endif
