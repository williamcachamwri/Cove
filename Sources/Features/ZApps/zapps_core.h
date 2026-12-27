#ifndef ZAPPS_CORE_H
#define ZAPPS_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Exact macOS 27 SpotlightUIInternal.SearchConstants & live AX measurements
#define ZA_WINDOW_WIDTH_PT              844.0
#define ZA_WINDOW_HEIGHT_PT             580.0
#define ZA_WINDOW_CORNER_RADIUS_PT       28.0
#define ZA_HEADER_HEIGHT_PT              59.0
#define ZA_SEPARATOR_HEIGHT_PT            1.0
#define ZA_FILTER_BAR_HEIGHT_PT          47.0
#define ZA_FILTER_PILL_HEIGHT_PT         26.0
#define ZA_FILTER_PILL_GAP_PT             8.0
#define ZA_CONTENT_INSET_H_PT            20.0
#define ZA_GRID_COLUMNS                   7
#define ZA_GRID_CELL_W_PT               115.0
#define ZA_GRID_CELL_H_PT                93.0
#define ZA_GRID_ICON_SIZE_PT             77.0
#define ZA_GRID_ROW_STRIDE_PT           103.5
#define ZA_SUGGESTED_MAX_COUNT            7

// Exact Apple ATXAppDirectoryCategory IDs (AppPredictionClient.framework)
typedef enum ZACategoryID : uint32_t {
    ZACategoryAll                 = 0,
    ZACategoryDeveloperTools      = 6026,
    ZACategoryUtilities           = 1010,
    ZACategoryProductivityFinance = 1004,
    ZACategorySocial              = 1001,
    ZACategoryEntertainment       = 1002,
    ZACategoryInformationReading  = 1006,
    ZACategoryCreativity          = 1003,
    ZACategoryGames               = 1000,
    ZACategoryEducation           = 1005,
    ZACategoryHealthFitness       = 1007,
    ZACategoryShoppingFood        = 1011,
    ZACategoryTravel              = 1012,
    ZACategoryOther               = 1008,
} ZACategoryID;

typedef struct ZACore ZACore;

typedef struct ZAAppRecordView {
    uint32_t app_id;
    uint32_t category_id;
    const char *path;
    const char *bundle_id;
    const char *display_name;
    const char *english_name;
    uint32_t launch_count;
    int64_t last_launch_sec;
    bool is_running;
} ZAAppRecordView;

typedef struct ZACategoryPillView {
    uint32_t category_id;
    const char *title;
    uint32_t app_count;
} ZACategoryPillView;

typedef struct ZASearchHit {
    uint32_t app_index;
    int32_t score;
} ZASearchHit;

typedef struct ZAQueryResult {
    bool is_search_mode;
    bool app_store_fallback;
    uint32_t suggested_count;
    const uint32_t *suggested_indices; // Section 0 (up to 7 apps) in browse mode
    uint32_t item_count;
    const uint32_t *item_indices;      // Section 1 (browse/category) or ranked search matches
    uint32_t top_match_index;          // UINT32_MAX if none
    const char *inline_completion;     // e.g. ".app — Mở" or " — Tìm kiếm trong App Store"
    const char *completion_action;     // e.g. "Mở" / "Open" / "Tìm kiếm trong App Store"
} ZAQueryResult;

typedef struct ZASpringState {
    double pos;
    double vel;
} ZASpringState;

typedef struct ZATouchPoint {
    float x;
    float y;
    int32_t state;
    float size;
} ZATouchPoint;

typedef enum ZAGesturePhase : uint32_t {
    ZAGesturePhaseIdle      = 0,
    ZAGesturePhaseBegan     = 1,
    ZAGesturePhaseChanged   = 2,
    ZAGesturePhaseCommitted = 3,
    ZAGesturePhaseCancelled = 4,
} ZAGesturePhase;

typedef struct ZAGestureOutput {
    uint32_t phase;
    bool is_opening;
    double progress;
    double velocity;
} ZAGestureOutput;

// Lifecycle
ZACore *za_core_create(const char *frecency_path, bool prefer_vietnamese);
void za_core_destroy(ZACore *core);
void za_core_set_locale_vietnamese(ZACore *core, bool prefer_vietnamese);

// Fast POSIX discovery in Zig (fills paths buffer with discovered .app bundle paths)
// Callback invoked once per unique discovered .app path during scan.
typedef void (*ZADiscoverCallback)(void *ctx, const char *app_path);
uint32_t za_scan_application_directories(const char *home_dir,
                                         bool include_utilities,
                                         ZADiscoverCallback cb,
                                         void *ctx);

// Index management (called when rebuilding/hydrating from AppKit/CoreServices metadata)
void za_core_begin_rebuild(ZACore *core);
bool za_core_add_app(ZACore *core,
                     const char *path,
                     const char *bundle_id,
                     const char *display_name,
                     const char *english_name,
                     const char *ls_category_uti,
                     bool is_running);
void za_core_finish_rebuild(ZACore *core);

// Live running-state update without full rescan
void za_core_clear_running(ZACore *core);
void za_core_mark_running_bundle(ZACore *core, const char *bundle_id);

// Launch frecency tracking (persists tiny binary frecency.bin)
void za_core_record_launch(ZACore *core, uint32_t app_index, int64_t unix_sec);
void za_core_save_frecency(ZACore *core);

// Read-only table accessors
uint32_t za_core_app_count(const ZACore *core);
bool za_core_get_app(const ZACore *core, uint32_t app_index, ZAAppRecordView *out_view);

// Category pills (non-empty categories in Apple Apps.app order)
uint32_t za_core_category_count(const ZACore *core);
bool za_core_get_category(const ZACore *core, uint32_t cat_slot, ZACategoryPillView *out_view);
const char *za_category_localized_name(uint32_t category_id, bool prefer_vietnamese);
uint32_t za_category_from_ls_uti(const char *ls_category_uti, const char *bundle_id);

// Zero-allocation sub-50us query evaluation (results point to core-owned scratch buffers)
ZAQueryResult za_core_query(ZACore *core,
                            const char *query_utf8,
                            uint32_t selected_category_id,
                            bool show_suggestions);

// Deterministic frame-rate-independent spring integrator (60Hz / 120Hz ProMotion)
typedef enum {
    ZAMotionReveal, ZAMotionDismiss, ZAMotionLaunch, ZAMotionContent,
    ZAMotionFilter, ZAMotionFocus, ZAMotionHighlight
} ZAMotionChannel;

bool za_motion_advance(ZASpringState *state, double target, ZAMotionChannel channel,
                       double dt, bool reduced);

bool za_spring_step(ZASpringState *state,
                    double target,
                    double stiffness,
                    double damping,
                    double dt_sec,
                    bool clamp_overshoot);

// Zero-alloc 4/5-finger trackpad pinch gesture recognizer (1:1 macOS Launchpad/Apps gesture)
void za_gesture_reset(ZACore *core);
ZAGestureOutput za_gesture_feed_frame(ZACore *core,
                                      const ZATouchPoint *touches,
                                      uint32_t touch_count,
                                      double timestamp_sec,
                                      double aspect_ratio,
                                      bool panel_is_open);

#ifdef __cplusplus
}
#endif

#endif // ZAPPS_CORE_H
