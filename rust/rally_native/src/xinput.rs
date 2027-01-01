use godot::prelude::*;
use windows::Win32::UI::Input::XboxController::{XInputGetState, XINPUT_STATE};

#[derive(GodotClass)]
#[class(init, base=RefCounted)]
struct RallyXInput;

#[godot_api]
impl RallyXInput {
    #[func]
    fn read_slot(&self, slot: i32) -> PackedInt32Array {
        let mut state = XINPUT_STATE::default();
        // SAFETY: state is writable for the entire synchronous call.
        if !(0..4).contains(&slot) || unsafe { XInputGetState(slot as u32, &mut state) } != 0 {
            return PackedInt32Array::new();
        }
        let pad = state.Gamepad;
        PackedInt32Array::from(&[
            pad.wButtons.0 as i32,
            pad.sThumbLX as i32,
            -(pad.sThumbLY as i32),
            pad.sThumbRX as i32,
            -(pad.sThumbRY as i32),
            pad.bLeftTrigger as i32,
            pad.bRightTrigger as i32,
        ][..])
    }
}
