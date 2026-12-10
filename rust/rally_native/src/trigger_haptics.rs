use godot::builtin::PackedInt32Array;
use godot::classes::RefCounted;
use godot::prelude::*;

#[cfg(target_os = "windows")]
use windows::Gaming::Input::{Gamepad, GamepadVibration, RawGameController};

const MICROSOFT_VID: u16 = 0x045E;

/// Returns true when the given USB/Bluetooth VID/PID corresponds to a controller
/// known to expose independent LT/RT Impulse Trigger motors via Windows.Gaming.Input.
pub fn is_impulse_trigger_capable(vendor_id: u16, product_id: u16) -> bool {
    if vendor_id != MICROSOFT_VID {
        return false;
    }
    matches!(
        product_id,
        0x02D1 // Xbox One (original)
            | 0x02DD // Xbox One (2015 firmware / 3.5mm)
            | 0x02E0 // Xbox One S (Bluetooth old FW)
            | 0x02E3 // Xbox One Elite
            | 0x02EA // Xbox One S (USB)
            | 0x02FD // Xbox One S (Bluetooth)
            | 0x0B00 // Xbox Elite Series 2 (USB)
            | 0x0B05 // Xbox Elite Series 2 (Bluetooth)
            | 0x0B0A // Xbox Adaptive Controller (USB)
            | 0x0B0C // Xbox Adaptive Controller (Bluetooth)
            | 0x0B12 // Xbox Series X|S (USB)
            | 0x0B13 // Xbox Series X|S (Bluetooth)
            | 0x0B20 // Xbox Series X|S (BLE)
            | 0x0B22 // Xbox Elite Series 2 (BLE)
    )
}

#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct RustTriggerHaptics {
    #[cfg(target_os = "windows")]
    capable_gamepads: Vec<(Gamepad, u16, u16)>,
    detected_vid: i32,
    detected_pid: i32,
    has_capable: bool,
    last_lm: f64,
    last_rm: f64,
    last_lt: f64,
    last_rt: f64,
    base: Base<RefCounted>,
}

#[godot_api]
impl IRefCounted for RustTriggerHaptics {
    fn init(base: Base<RefCounted>) -> Self {
        let mut instance = Self {
            #[cfg(target_os = "windows")]
            capable_gamepads: Vec::new(),
            detected_vid: 0,
            detected_pid: 0,
            has_capable: false,
            last_lm: 0.0,
            last_rm: 0.0,
            last_lt: 0.0,
            last_rt: 0.0,
            base,
        };
        instance.refresh_devices_internal();
        instance
    }
}

impl Drop for RustTriggerHaptics {
    fn drop(&mut self) {
        self.stop_internal();
    }
}

impl RustTriggerHaptics {
    #[cfg(target_os = "windows")]
    fn refresh_devices_internal(&mut self) -> bool {
        self.capable_gamepads.clear();
        self.detected_vid = 0;
        self.detected_pid = 0;
        self.has_capable = false;

        let Ok(gamepads) = Gamepad::Gamepads() else {
            return false;
        };
        let Ok(count) = gamepads.Size() else {
            return false;
        };
        for idx in 0..count {
            let Ok(gp) = gamepads.GetAt(idx) else {
                continue;
            };
            let Ok(raw) = RawGameController::FromGameController(&gp) else {
                continue;
            };
            let vid = raw.HardwareVendorId().unwrap_or(0);
            let pid = raw.HardwareProductId().unwrap_or(0);
            if is_impulse_trigger_capable(vid, pid) {
                if !self.has_capable {
                    self.detected_vid = i32::from(vid);
                    self.detected_pid = i32::from(pid);
                    self.has_capable = true;
                }
                self.capable_gamepads.push((gp, vid, pid));
            }
        }
        self.has_capable
    }

    #[cfg(not(target_os = "windows"))]
    fn refresh_devices_internal(&mut self) -> bool {
        self.detected_vid = 0;
        self.detected_pid = 0;
        self.has_capable = false;
        false
    }

    #[cfg(target_os = "windows")]
    fn set_vibration_internal(
        &mut self,
        left_motor: f64,
        right_motor: f64,
        left_trigger: f64,
        right_trigger: f64,
    ) -> bool {
        if self.capable_gamepads.is_empty() {
            self.has_capable = false;
            return false;
        }
        let lm = left_motor.clamp(0.0, 1.0);
        let rm = right_motor.clamp(0.0, 1.0);
        let lt = left_trigger.clamp(0.0, 1.0);
        let rt = right_trigger.clamp(0.0, 1.0);
        let vibration = GamepadVibration {
            LeftMotor: lm,
            RightMotor: rm,
            LeftTrigger: lt,
            RightTrigger: rt,
        };
        let mut any_ok = false;
        for (gp, _, _) in &self.capable_gamepads {
            if gp.SetVibration(vibration).is_ok() {
                any_ok = true;
            }
        }
        if any_ok {
            self.last_lm = lm;
            self.last_rm = rm;
            self.last_lt = lt;
            self.last_rt = rt;
        } else {
            self.capable_gamepads.clear();
            self.has_capable = false;
            self.last_lm = 0.0;
            self.last_rm = 0.0;
            self.last_lt = 0.0;
            self.last_rt = 0.0;
        }
        any_ok
    }

    #[cfg(not(target_os = "windows"))]
    fn set_vibration_internal(
        &mut self,
        _left_motor: f64,
        _right_motor: f64,
        _left_trigger: f64,
        _right_trigger: f64,
    ) -> bool {
        false
    }

    fn stop_internal(&mut self) {
        if self.has_capable
            && (self.last_lm > 0.0
                || self.last_rm > 0.0
                || self.last_lt > 0.0
                || self.last_rt > 0.0)
        {
            let _ = self.set_vibration_internal(0.0, 0.0, 0.0, 0.0);
        }
        self.last_lm = 0.0;
        self.last_rm = 0.0;
        self.last_lt = 0.0;
        self.last_rt = 0.0;
    }
}

#[godot_api]
impl RustTriggerHaptics {
    #[func]
    fn refresh_devices(&mut self) -> bool {
        self.refresh_devices_internal()
    }

    #[func]
    fn has_impulse_triggers(&self) -> bool {
        self.has_capable
    }

    #[func]
    fn get_detected_vid_pid(&self) -> PackedInt32Array {
        PackedInt32Array::from(&[self.detected_vid, self.detected_pid])
    }

    #[func]
    fn set_vibration(
        &mut self,
        left_motor: f64,
        right_motor: f64,
        left_trigger: f64,
        right_trigger: f64,
    ) -> bool {
        self.set_vibration_internal(left_motor, right_motor, left_trigger, right_trigger)
    }

    #[func]
    fn set_trigger_vibration(&mut self, left_trigger: f64, right_trigger: f64) -> bool {
        self.set_vibration_internal(0.0, 0.0, left_trigger, right_trigger)
    }

    #[func]
    fn stop(&mut self) {
        self.stop_internal();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognizes_xbox_one_and_series_impulse_triggers() {
        assert!(is_impulse_trigger_capable(0x045E, 0x0B12)); // Xbox Series X|S USB
        assert!(is_impulse_trigger_capable(0x045E, 0x0B13)); // Xbox Series X|S BT
        assert!(is_impulse_trigger_capable(0x045E, 0x02D1)); // Xbox One
        assert!(is_impulse_trigger_capable(0x045E, 0x02EA)); // Xbox One S USB
        assert!(is_impulse_trigger_capable(0x045E, 0x0B00)); // Elite Series 2
    }

    #[test]
    fn rejects_xbox_360_and_unknown_controllers() {
        assert!(!is_impulse_trigger_capable(0x045E, 0x028E)); // Xbox 360 Wired
        assert!(!is_impulse_trigger_capable(0x045E, 0x028F)); // Xbox 360 Wireless
        assert!(!is_impulse_trigger_capable(0x045E, 0x0719)); // Xbox 360 Wireless Receiver
        assert!(!is_impulse_trigger_capable(0x054C, 0x0CE6)); // DualSense (different VID)
        assert!(!is_impulse_trigger_capable(0x0000, 0x0000));
    }
}
