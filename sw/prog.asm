; ============================================================
; Morse Code Generator
; Текст "SOS" хранится в RAM по адресу 0x00, таблица Морзе —
; по адресу 0x80. Светодиод подключён через MMIO по адресу 0xF0.
; ============================================================

.equ LED_ADDR,   0xF0
.equ MORSE_BASE, 0x80
.equ SPACE,      32

.text
start:
        LI   R3, MORSE_BASE     ; R3 = база таблицы Морзе
        LI   R7, LED_ADDR       ; R7 = адрес LED-регистра
        LI   R0, msg            ; R0 = указатель на строку

loop:
        LI   R2, 1              ; R2 = константа 1
        LOAD R1, [R0]           ; R1 = очередной ASCII-символ
        CMPI R1, 0
        BZ   done               ; 0x0000 — конец строки
        ADD  R0, R0, R2         ; R0++

        CMPI R1, SPACE
        BZ   word_gap           ; пробел — межсловный интервал

        CMPI R1, 97
        BLT upper_ready
        CMPI R1, 123
        BGE upper_ready
        LI R2, 32
        SUB R1, R1, R2
upper_ready:
        ; --- проверка: заглавная латинская буква A..Z ---
        LI   R2, 'A'
        SUB  R2, R1, R2         ; R2 = ch - 'A'
        CMPI R2, 0
        BLT  check_digit
        CMPI R2, 26
        BLT  idx

        ; --- проверка: цифра 0..9 ---
check_digit:
        LI   R2, '0'
        SUB  R2, R1, R2         ; R2 = ch - '0'
        CMPI R2, 0
        BLT  next               ; прочие символы пропускаем
        CMPI R2, 10
        BLT  add26
        BGE  next

add26:
        LI   R6, 26
        ADD  R2, R2, R6         ; индекс цифры = ch-'0'+26
        JUMP idx

next:
        JUMP loop

        ; --- загрузка кода символа из таблицы ---
idx:
        ADD  R6, R3, R2         ; R6 = &morse[index]
        LOAD R4, [R6]           ; R4 = [len:mask]
        LI   R2, 0xF
        AND  R5, R4, R2         ; R5 = длина кода
        LI   R2, 4
        SHR  R4, R4, R2         ; R4 = маска (бит 0 — первый символ)
        LI   R2, 1              ; R2 = константа 1

emit:
        CMPI R5, 0
        BZ   done_c             ; код символа закончился
        AND  R6, R4, R2         ; R6 = бит 0 маски: 0=точка, 1=тире
        SHR  R4, R4, R2         ; сдвигаем маску к следующему символу
        SUB  R5, R5, R2         ; R5--

        CMPI R6, 0
        BZ   dot
        LI   R6, 1
        STORE R6, [R7]          ; LED = 1 (включить, тире)
        WAIT 296                 ; тире
        JUMP led_off
dot:
        LI   R6, 1
        STORE R6, [R7]          ; LED = 1 (включить, точка)
        WAIT 97                  ; точка

led_off:
        LI   R6, 0
        STORE R6, [R7]          ; LED = 0 (выключить)
        WAIT 89                  ; внутрисимвольный интервал
        JUMP emit

done_c:
        WAIT 159                 ; межбуквенный интервал
        JUMP loop

word_gap:
        WAIT 400                 ; межсловный интервал
        JUMP loop

done:
        HALT

; ============================================================
; Данные: строка и таблица Морзе
; Формат слова таблицы: [15:4] маска, [3:0] длина (1..5).
; Бит 0 маски — первый символ: 0 = точка, 1 = тире.
; Порядок: A..Z (0x80..0x99), 0..9 (0x9A..0xA3).
; ============================================================
.data
.org 0x00
msg:
        .str "SOS"
        .word 0

.org 0x80
        .word 0x22, 0x14, 0x54, 0x13, 0x01, 0x44, 0x33, 0x04, 0x02
        .word 0xE4, 0x53, 0x24, 0x32, 0x12, 0x73, 0x64, 0xB4, 0x23
        .word 0x03, 0x11, 0x43, 0x84, 0x63, 0x94, 0xD4, 0x34
        .word 0x1F5, 0x1E5, 0x1C5, 0x185, 0x105, 0x005
        .word 0x015, 0x035, 0x075, 0x0F5
