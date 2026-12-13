"""Интерактивный мост pygame + cocotb для Reaction Tester.

Тактовый генератор 1 МГц находится в tb/tb_interactive.v, поэтому Python
не переключает clk на каждом такте. Мост просыпается раз в 1 мс модельного
времени, защёлкивает нажатия клавиш и обновляет окно не чаще 30 кадров/с.

REACTION_AUTOTEST=1 запускает автоматический сценарий (для make
test-interactive): нажатие -> ожидание LED -> нажатие -> проверка best.
"""

import os
import time

import cocotb
from cocotb.triggers import Timer
import pygame

AUTOTEST = os.environ.get("REACTION_AUTOTEST") == "1"
if AUTOTEST:
    os.environ.setdefault("SDL_VIDEODRIVER", "dummy")

CHUNK_US = 1000          # 1 мс модельного времени = 1000 тактов по 1 мкс
BEST_NONE = 0xFFFFFFFF

BG = (20, 24, 32)
FG = (230, 230, 230)
DIM = (120, 125, 135)
GREEN = (60, 240, 100)
RED = (255, 90, 70)
SEG_OFF = (45, 45, 50)


def draw_digit(screen, x, y, mask):
    for j, (dx, dy, w, h) in enumerate(
        [
            (8, 0, 36, 6),    # a: top
            (44, 6, 6, 35),   # b: top-right
            (44, 47, 6, 35),  # c: bottom-right
            (8, 82, 36, 6),   # d: bottom
            (0, 47, 6, 35),   # e: bottom-left
            (0, 6, 6, 35),    # f: top-left
            (8, 41, 36, 6),   # g: middle
        ]
    ):
        color = RED if mask & (1 << j) else SEG_OFF
        pygame.draw.rect(screen, color, (x + dx, y + dy, w, h))


def draw_screen(screen, font, small, led_on, button_down, best, last, segments, status):
    screen.fill(BG)

    pygame.draw.circle(screen, GREEN if led_on else (60, 65, 70), (400, 45), 30)
    screen.blit(small.render("LED", True, DIM), (385, 80))

    # Значение best и последний результат.
    best_text = "----" if best == BEST_NONE else f"BEST: {best} us"
    last_text = "" if last is None else f"LAST: {last} us"
    screen.blit(font.render(best_text, True, FG), (30, 16))
    if last_text:
        screen.blit(small.render(last_text, True, DIM), (30, 50))

    # Индикатор нажатой клавиши.
    key_color = GREEN if button_down else (60, 65, 70)
    pygame.draw.rect(screen, key_color, (700, 14, 110, 38), border_radius=6)
    screen.blit(small.render("SPACE", True, BG if button_down else FG), (721, 24))

    # Восемь семисегментных разрядов, старший слева.
    for i in range(8):
        x = 55 + (7 - i) * 78
        mask = (segments >> (7 * i)) & 0x7F
        draw_digit(screen, x, 105, mask)

    screen.blit(font.render(status, True, FG), (30, 245))


@cocotb.test()
async def interactive(dut):
    pygame.init()
    screen = pygame.display.set_mode((840, 300))
    pygame.display.set_caption("Reaction Tester")
    font = pygame.font.SysFont("monospace", 26, bold=True)
    small = pygame.font.SysFont("monospace", 18)

    dut.rst.value = 1
    dut.button.value = 0
    for _ in range(5):
        await Timer(CHUNK_US, units="us")
    dut.rst.value = 0

    key_down = False
    press_pending = False
    last_draw = 0.0
    last_result = None
    last_capture = None
    running = True

    auto_state = "wait_start"
    auto_wait = 0
    auto_best = None
    auto_fail = None
    auto_led_seen = False

    try:
        while running:
            if AUTOTEST:
                if auto_state == "wait_start":
                    if auto_wait >= 2:
                        pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=pygame.K_SPACE))
                        auto_state = "down0"
                        auto_wait = 0
                elif auto_state == "down0":
                    if auto_wait >= 1:
                        pygame.event.post(pygame.event.Event(pygame.KEYUP, key=pygame.K_SPACE))
                        auto_state = "wait_led"
                        auto_wait = 0
                elif auto_state == "wait_led":
                    if int(dut.led.value):
                        auto_led_seen = True
                        auto_state = "led_on"
                        auto_wait = 0
                    elif auto_wait > 3000:
                        auto_fail = "LED не загорелся за 3 с модельного времени"
                        running = False
                elif auto_state == "led_on":
                    if auto_wait >= 10:
                        pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=pygame.K_SPACE))
                        auto_state = "down1"
                        auto_wait = 0
                elif auto_state == "down1":
                    if auto_wait >= 1:
                        pygame.event.post(pygame.event.Event(pygame.KEYUP, key=pygame.K_SPACE))
                        auto_state = "wait_best"
                        auto_wait = 0
                elif auto_state == "wait_best":
                    best_now = int(dut.best.value)
                    if best_now != BEST_NONE:
                        auto_best = best_now
                        auto_state = "wait_segments"
                        auto_wait = 0
                    elif auto_wait > 1000:
                        auto_fail = "best не обновился после реакции"
                        running = False
                elif auto_state == "wait_segments":
                    if int(dut.segments.value) != 0:
                        running = False
                    elif auto_wait > 20:
                        auto_fail = "segments не обновились после best"
                        running = False

            for event in pygame.event.get():
                if event.type == pygame.QUIT:
                    running = False
                elif event.type == pygame.KEYDOWN:
                    if event.key == pygame.K_ESCAPE:
                        running = False
                    elif event.key == pygame.K_SPACE and not key_down:
                        key_down = True
                        press_pending = True
                elif event.type == pygame.KEYUP:
                    if event.key == pygame.K_SPACE:
                        key_down = False

            # Импульс длится минимум один чанк (1 мс), даже если KEYUP
            # пришёл в той же пачке событий, что и KEYDOWN.
            if press_pending or key_down:
                dut.button.value = 1
                press_pending = False
            else:
                dut.button.value = 0

            await Timer(CHUNK_US, units="us")

            if AUTOTEST:
                auto_wait += 1

            led_on = int(dut.led.value)
            valid = int(dut.u_soc.valid.value)
            capture = int(dut.u_soc.capture.value)
            best = int(dut.best.value)
            segments = int(dut.segments.value)

            if valid and not led_on and capture != last_capture:
                last_capture = capture
                last_result = capture

            if not AUTOTEST:
                now = time.monotonic()
                if now - last_draw >= 1.0 / 30.0:
                    last_draw = now
                    if led_on:
                        status = "LED ON - tap SPACE now!"
                    elif best == BEST_NONE:
                        status = "Tap SPACE (press & release) to start"
                    else:
                        status = "Tap SPACE (press & release) for a new round"
                    if best == BEST_NONE and last_result is None:
                        status += "  (click window first)"
                    draw_screen(screen, font, small, led_on, key_down, best, last_result,
                                segments, status)
                    pygame.display.flip()

        if AUTOTEST:
            if auto_fail is not None:
                raise AssertionError(auto_fail)
            if not auto_led_seen or auto_best is None:
                raise AssertionError("автотест не дошёл до результата")
            if auto_best <= 0 or auto_best >= 100000:
                raise AssertionError(f"неправдоподобный best={auto_best}")
            value = int(dut.best.value)
            if value != auto_best:
                raise AssertionError(f"best изменился: {value} != {auto_best}")
            if int(dut.segments.value) == 0:
                raise AssertionError("segments не обновились")
            cocotb.log.info("PASS auto interactive: best=%d us, segments=%x",
                            auto_best, int(dut.segments.value))
    finally:
        pygame.quit()
