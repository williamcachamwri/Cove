const std = @import("std");

pub const SpringState = extern struct {
    pos: f64,
    vel: f64,
};

/// Ultra-fast sub-stepped frame-rate-independent spring integrator (identical settling across 60Hz, 120Hz ProMotion, and hitches).
pub fn step(
    state: *SpringState,
    target: f64,
    stiffness: f64,
    damping: f64,
    dt_raw: f64,
    clamp_overshoot: bool,
) bool {
    const dt = @max(0.0005, @min(dt_raw, 0.10));
    var pos = state.pos;
    var vel = state.vel;
    const prev_sign = target - pos;

    if (dt <= (1.0 / 120.0) + 1e-5) {
        // 99.9% hot path on 120Hz ProMotion: exact 2x sub-step with zero divisions
        const h = dt * 0.5;
        vel += (-stiffness * (pos - target) - damping * vel) * h;
        pos += vel * h;
        vel += (-stiffness * (pos - target) - damping * vel) * h;
        pos += vel * h;
    } else {
        const steps: usize = @max(@as(usize, 2), @as(usize, @intFromFloat(@ceil(dt * 240.0))));
        const h = dt / @as(f64, @floatFromInt(steps));
        for (0..steps) |_| {
            vel += (-stiffness * (pos - target) - damping * vel) * h;
            pos += vel * h;
        }
    }

    if (clamp_overshoot) {
        if ((prev_sign > 0.0 and pos > target) or (prev_sign < 0.0 and pos < target)) {
            pos = target;
            vel = 0.0;
        }
    }

    if (@abs(target - pos) < 0.0008 and @abs(vel) < 0.004) {
        state.pos = target;
        state.vel = 0.0;
        return true;
    }
    state.pos = pos;
    state.vel = vel;
    return false;
}

test "spring convergence parity 60Hz vs 120Hz" {
    var s60 = SpringState{ .pos = 0.0, .vel = 0.0 };
    var s120 = SpringState{ .pos = 0.0, .vel = 0.0 };
    for (0..30) |_| _ = step(&s60, 1.0, 340.0, 30.0, 1.0 / 60.0, false);
    for (0..60) |_| _ = step(&s120, 1.0, 340.0, 30.0, 1.0 / 120.0, false);
    try std.testing.expect(@abs(s60.pos - s120.pos) < 0.002);
    try std.testing.expect(s120.pos > 0.98);
}
