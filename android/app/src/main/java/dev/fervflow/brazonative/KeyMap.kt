// SPDX-License-Identifier: GPL-3.0-only
package dev.fervflow.brazonative

import android.view.KeyEvent

/**
 * Maps Android KeyEvent to Linux evdev key codes for the Wayland keyboard.
 * Hardware keyboards report a Linux scan code directly; the fallback table
 * covers keyboards/emulators that only deliver Android key codes.
 */
object KeyMap {
    // Linux evdev codes (include/uapi/linux/input-event-codes.h).
    const val KEY_ESC = 1
    const val KEY_1 = 2
    const val KEY_0 = 11
    const val KEY_MINUS = 12
    const val KEY_EQUAL = 13
    const val KEY_BACKSPACE = 14
    const val KEY_TAB = 15
    const val KEY_Q = 16
    const val KEY_LEFTBRACE = 26
    const val KEY_RIGHTBRACE = 27
    const val KEY_ENTER = 28
    const val KEY_LEFTCTRL = 29
    const val KEY_A = 30
    const val KEY_SEMICOLON = 39
    const val KEY_APOSTROPHE = 40
    const val KEY_GRAVE = 41
    const val KEY_LEFTSHIFT = 42
    const val KEY_BACKSLASH = 43
    const val KEY_Z = 44
    const val KEY_COMMA = 51
    const val KEY_DOT = 52
    const val KEY_SLASH = 53
    const val KEY_RIGHTSHIFT = 54
    const val KEY_LEFTALT = 56
    const val KEY_SPACE = 57
    const val KEY_CAPSLOCK = 58
    const val KEY_F1 = 59
    const val KEY_F10 = 68
    const val KEY_F11 = 87
    const val KEY_F12 = 88
    const val KEY_RIGHTCTRL = 97
    const val KEY_RIGHTALT = 100
    const val KEY_HOME = 102
    const val KEY_UP = 103
    const val KEY_PAGEUP = 104
    const val KEY_LEFT = 105
    const val KEY_RIGHT = 106
    const val KEY_END = 107
    const val KEY_DOWN = 108
    const val KEY_PAGEDOWN = 109
    const val KEY_INSERT = 110
    const val KEY_DELETE = 111
    const val KEY_LEFTMETA = 125
    const val KEY_RIGHTMETA = 126
    const val KEY_COMPOSE = 127
    const val KEY_SYSRQ = 99

    private val charToEvdev = mapOf(
        'q' to 16, 'w' to 17, 'e' to 18, 'r' to 19, 't' to 20, 'y' to 21,
        'u' to 22, 'i' to 23, 'o' to 24, 'p' to 25,
        'a' to 30, 's' to 31, 'd' to 32, 'f' to 33, 'g' to 34, 'h' to 35,
        'j' to 36, 'k' to 37, 'l' to 38,
        'z' to 44, 'x' to 45, 'c' to 46, 'v' to 47, 'b' to 48, 'n' to 49,
        'm' to 50,
        '1' to 2, '2' to 3, '3' to 4, '4' to 5, '5' to 6, '6' to 7, '7' to 8,
        '8' to 9, '9' to 10, '0' to 11,
        '-' to 12, '=' to 13, '[' to 26, ']' to 27, ';' to 39, '\'' to 40,
        '`' to 41, '\\' to 43, ',' to 51, '.' to 52, '/' to 53, ' ' to 57,
        '\n' to 28, '\t' to 15,
    )

    /**
     * Left Alt is the Brazo modifier convention carried over from the original
     * Brazo desktop: the Linux session binds Super, so a physical left Alt is
     * translated to Meta/Super while right Alt remains AltGr. Set
     * [leftAltAsMeta] to false for raw Alt behaviour (for example diagnostics).
     */
    fun evdevFromKeyEvent(event: KeyEvent, leftAltAsMeta: Boolean = true): Int? {
        val code = if (event.scanCode > 0) event.scanCode
        else fromAndroidKeyCode(event.keyCode, event.unicodeChar)
        return if (leftAltAsMeta && code == KEY_LEFTALT) KEY_LEFTMETA else code
    }

    private fun fromAndroidKeyCode(keyCode: Int, unicode: Int): Int? {
        when (keyCode) {
            KeyEvent.KEYCODE_ESCAPE -> return KEY_ESC
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> return KEY_ENTER
            KeyEvent.KEYCODE_DEL -> return KEY_BACKSPACE
            KeyEvent.KEYCODE_FORWARD_DEL -> return KEY_DELETE
            KeyEvent.KEYCODE_TAB -> return KEY_TAB
            KeyEvent.KEYCODE_SPACE -> return KEY_SPACE
            KeyEvent.KEYCODE_DPAD_UP -> return KEY_UP
            KeyEvent.KEYCODE_DPAD_DOWN -> return KEY_DOWN
            KeyEvent.KEYCODE_DPAD_LEFT -> return KEY_LEFT
            KeyEvent.KEYCODE_DPAD_RIGHT -> return KEY_RIGHT
            KeyEvent.KEYCODE_MOVE_HOME -> return KEY_HOME
            KeyEvent.KEYCODE_MOVE_END -> return KEY_END
            KeyEvent.KEYCODE_PAGE_UP -> return KEY_PAGEUP
            KeyEvent.KEYCODE_PAGE_DOWN -> return KEY_PAGEDOWN
            KeyEvent.KEYCODE_INSERT -> return KEY_INSERT
            KeyEvent.KEYCODE_CTRL_LEFT -> return KEY_LEFTCTRL
            KeyEvent.KEYCODE_CTRL_RIGHT -> return KEY_RIGHTCTRL
            KeyEvent.KEYCODE_SHIFT_LEFT -> return KEY_LEFTSHIFT
            KeyEvent.KEYCODE_SHIFT_RIGHT -> return KEY_RIGHTSHIFT
            KeyEvent.KEYCODE_ALT_LEFT -> return KEY_LEFTALT
            KeyEvent.KEYCODE_ALT_RIGHT -> return KEY_RIGHTALT
            KeyEvent.KEYCODE_META_LEFT -> return KEY_LEFTMETA
            KeyEvent.KEYCODE_META_RIGHT -> return KEY_RIGHTMETA
            KeyEvent.KEYCODE_CAPS_LOCK -> return KEY_CAPSLOCK
            KeyEvent.KEYCODE_BACK -> return KEY_ESC
            KeyEvent.KEYCODE_MINUS -> return KEY_MINUS
            KeyEvent.KEYCODE_EQUALS -> return KEY_EQUAL
            KeyEvent.KEYCODE_LEFT_BRACKET -> return KEY_LEFTBRACE
            KeyEvent.KEYCODE_RIGHT_BRACKET -> return KEY_RIGHTBRACE
            KeyEvent.KEYCODE_BACKSLASH -> return KEY_BACKSLASH
            KeyEvent.KEYCODE_SEMICOLON -> return KEY_SEMICOLON
            KeyEvent.KEYCODE_APOSTROPHE -> return KEY_APOSTROPHE
            KeyEvent.KEYCODE_GRAVE -> return KEY_GRAVE
            KeyEvent.KEYCODE_COMMA -> return KEY_COMMA
            KeyEvent.KEYCODE_PERIOD -> return KEY_DOT
            KeyEvent.KEYCODE_SLASH -> return KEY_SLASH
            KeyEvent.KEYCODE_F1 -> return KEY_F1
            KeyEvent.KEYCODE_F2 -> return 60
            KeyEvent.KEYCODE_F3 -> return 61
            KeyEvent.KEYCODE_F4 -> return 62
            KeyEvent.KEYCODE_F5 -> return 63
            KeyEvent.KEYCODE_F6 -> return 64
            KeyEvent.KEYCODE_F7 -> return 65
            KeyEvent.KEYCODE_F8 -> return 66
            KeyEvent.KEYCODE_F9 -> return 67
            KeyEvent.KEYCODE_F10 -> return KEY_F10
            KeyEvent.KEYCODE_F11 -> return KEY_F11
            KeyEvent.KEYCODE_F12 -> return KEY_F12
            KeyEvent.KEYCODE_SYSRQ -> return KEY_SYSRQ
        }
        if (keyCode in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z) {
            val ch = ('a' + (keyCode - KeyEvent.KEYCODE_A))
            return charToEvdev[ch]
        }
        if (keyCode in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9) {
            val digit = (keyCode - KeyEvent.KEYCODE_0 + 10) % 10
            return charToEvdev[digit.digitToChar()]
        }
        if (unicode != 0) {
            val ch = unicode.toChar().lowercaseChar()
            return charToEvdev[ch]
        }
        return null
    }
}
