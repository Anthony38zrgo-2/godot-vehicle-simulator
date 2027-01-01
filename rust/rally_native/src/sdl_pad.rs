use godot::prelude::*;
use sdl3_sys::everything::*;
use std::ptr::NonNull;

// This private, statically linked SDL instance runs on Godot's main thread.
// It owns only the gamepad subsystem and never takes over the game window.
#[derive(GodotClass)]
#[class(init, base=RefCounted)]
struct RallySdlPad {
    pad: Option<NonNull<SDL_Gamepad>>,
    initialized: bool,
}

impl Drop for RallySdlPad {
    fn drop(&mut self) {
        self.close();
    }
}

#[godot_api]
impl RallySdlPad {
    #[func]
    fn close(&mut self) {
        // SAFETY: each successful open/init is paired with exactly one close/quit.
        unsafe {
            if let Some(pad) = self.pad.take() {
                SDL_RumbleGamepad(pad.as_ptr(), 0, 0, 0);
                SDL_CloseGamepad(pad.as_ptr());
            }
            if self.initialized {
                SDL_QuitSubSystem(SDL_INIT_GAMEPAD);
                self.initialized = false;
            }
        }
    }

    #[func]
    fn discover(&mut self) -> GString {
        // SAFETY: SDL owns handles until CloseGamepad. GetGamepads returns a
        // separately allocated list of count IDs, released even on success.
        unsafe {
            if !self.initialized {
                SDL_SetMainReady();
                SDL_SetHint(
                    c"SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS".as_ptr(),
                    c"1".as_ptr(),
                );
                self.initialized = SDL_InitSubSystem(SDL_INIT_GAMEPAD);
                if !self.initialized {
                    return GString::new();
                }
            }
            SDL_PumpEvents();
            if self.pad.is_none() {
                let mut count = 0;
                let ids = SDL_GetGamepads(&mut count);
                if !ids.is_null() {
                    for idx in 0..count {
                        self.pad = NonNull::new(SDL_OpenGamepad(*ids.add(idx as usize)));
                        if self.pad.is_some() {
                            break;
                        }
                    }
                    SDL_free(ids.cast());
                }
            }
            let Some(pad) = self.pad else {
                return GString::new();
            };
            let family = match SDL_GetGamepadType(pad.as_ptr()) {
                SDL_GAMEPAD_TYPE_PS3 | SDL_GAMEPAD_TYPE_PS4 | SDL_GAMEPAD_TYPE_PS5 => "ps",
                SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_PRO
                | SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_LEFT
                | SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_RIGHT
                | SDL_GAMEPAD_TYPE_NINTENDO_SWITCH_JOYCON_PAIR => "switch",
                SDL_GAMEPAD_TYPE_XBOX360 | SDL_GAMEPAD_TYPE_XBOXONE => "xbox",
                _ => match SDL_GetGamepadVendor(pad.as_ptr()) {
                    0x054c => "ps",
                    0x057e => "switch",
                    _ => "generic",
                },
            };
            family.into()
        }
    }

    #[func]
    fn sample(&mut self) -> PackedInt32Array {
        let Some(handle) = self.pad else {
            return PackedInt32Array::new();
        };
        let pad = handle.as_ptr();
        // SAFETY: poll only the owned handle. SDL and Godot share the standard
        // positional order of the first 21 buttons and the first six axes.
        unsafe {
            SDL_PumpEvents();
            SDL_FlushEvents(SDL_EVENT_FIRST.0, SDL_EVENT_LAST.0);
            if !SDL_GamepadConnected(pad) {
                self.close();
                return PackedInt32Array::new();
            }
            let mut state = [0i32; 7];
            for i in 0..21 {
                if SDL_GetGamepadButton(pad, SDL_GamepadButton(i)) {
                    state[0] |= 1 << i;
                }
            }
            for i in 0..6 {
                state[i + 1] = i32::from(SDL_GetGamepadAxis(pad, SDL_GamepadAxis(i as i32)));
            }
            PackedInt32Array::from(&state[..])
        }
    }

    #[func]
    fn rumble(&self, strong: f32, weak: f32, ms: i32) -> bool {
        let Some(pad) = self.pad else { return false };
        let scale = |v: f32| (v.clamp(0.0, 1.0) * 65535.0) as u16;
        // SAFETY: no handle escapes this instance; cap the duration for focus loss.
        unsafe {
            SDL_RumbleGamepad(
                pad.as_ptr(),
                scale(strong),
                scale(weak),
                ms.clamp(0, 500) as u32,
            )
        }
    }
}
