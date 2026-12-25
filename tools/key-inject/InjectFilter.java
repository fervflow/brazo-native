// SPDX-License-Identifier: GPL-3.0-only
// Development helper: inject key events through Android's accessibility
// input filter, which is the path a physical keyboard takes before system
// shortcut handling. `adb shell input keyevent` intentionally bypasses this
// filter, so it cannot exercise BrazoKeyService.
//
// Run with app_process on the device via tools/device-key-inject-filter.sh.
// Token format: KEYCODE_NAME[:SCANCODE]:DOWN|UP (comma/space separated).

import android.os.IBinder;
import android.os.SystemClock;
import android.view.InputDevice;
import android.view.InputEvent;
import android.view.KeyEvent;
import java.lang.reflect.Field;
import java.lang.reflect.Method;

public class InjectFilter {
    static int keyCodeFromName(String name) throws Exception {
        String field = name.startsWith("KEYCODE_") ? name : "KEYCODE_" + name;
        Field f = KeyEvent.class.getField(field);
        return f.getInt(null);
    }

    public static void main(String[] args) throws Exception {
        Class<?> sm = Class.forName("android.os.ServiceManager");
        Object binder = sm.getMethod("getService", String.class).invoke(null, "accessibility");
        Class<?> stub = Class.forName("android.view.accessibility.IAccessibilityManager$Stub");
        Object manager = stub.getMethod("asInterface", IBinder.class).invoke(null, binder);

        Method inject = null;
        for (Method m : manager.getClass().getMethods()) {
            if (m.getName().equals("injectInputEventToInputFilter")) {
                inject = m;
                break;
            }
        }
        if (inject == null) {
            throw new RuntimeException("injectInputEventToInputFilter not found");
        }

        long time = SystemClock.uptimeMillis();
        long downTime = time;
        int count = 0;
        for (String token : String.join(" ", args).split("[,\\s]+")) {
            if (token.isEmpty()) {
                continue;
            }
            String[] parts = token.split(":");
            int keyCode = keyCodeFromName(parts[0]);
            int scanCode = 0;
            int action = KeyEvent.ACTION_DOWN;
            if (parts.length >= 2) {
                if (parts[1].equalsIgnoreCase("UP")) {
                    action = KeyEvent.ACTION_UP;
                } else if (parts[1].equalsIgnoreCase("DOWN")) {
                    action = KeyEvent.ACTION_DOWN;
                } else {
                    scanCode = Integer.parseInt(parts[1]);
                    if (parts.length >= 3) {
                        action = parts[2].equalsIgnoreCase("UP")
                            ? KeyEvent.ACTION_UP : KeyEvent.ACTION_DOWN;
                    }
                }
            }
            KeyEvent event = new KeyEvent(
                downTime, time, action, keyCode, 0, 0, -1, scanCode, 0,
                InputDevice.SOURCE_KEYBOARD
            );
            try {
                inject.invoke(manager, event);
            } catch (java.lang.reflect.InvocationTargetException ite) {
                System.err.println("inject failed: " + ite.getCause());
                ite.getCause().printStackTrace();
                System.exit(1);
            }
            count++;
            time += 25;
            Thread.sleep(25);
        }
        System.out.println("injected=" + count);
    }
}
