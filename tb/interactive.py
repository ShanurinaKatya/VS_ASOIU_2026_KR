"""Интерактивный мост pygame + cocotb для Reaction Tester.

Тактовый генератор 1 МГц находится в tb/tb_interactive.v, поэтому Python
не переключает clk на каждом такте. Мост просыпается раз в 1 мс модельного
времени, защёлкивает нажатия клавиш и обновляет окно не чаще 30 кадров/с.

REACTION_AUTOTEST=1 запускает автоматический сценарий (для make
test-interactive): нажатие -> ожидание LED -> нажатие -> проверка best.
"""

import os   # доступ к переменным окружения и настройке SDL
import time  # монотонное время для ограничения частоты кадров

import cocotb  # декоратор и логирование тестов cocotb
from cocotb.triggers import Timer  # ожидание заданного модельного времени
import pygame  # окно, ввод с клавиатуры и отрисовка

AUTOTEST = os.environ.get("REACTION_AUTOTEST") == "1"  # включён ли автоматический сценарий
if AUTOTEST:  # в автотесте окно не должно требовать реальный дисплей
    os.environ.setdefault("SDL_VIDEODRIVER", "dummy")  # выбираем dummy-видеодрайвер

CHUNK_US = 1000          # 1 мс модельного времени = 1000 тактов по 1 мкс
BEST_NONE = 0xFFFFFFFF   # значение best, означающее «результата ещё нет»

BG = (20, 24, 32)        # цвет фона окна (RGB)
FG = (230, 230, 230)     # основной цвет текста
DIM = (120, 125, 135)    # приглушённый цвет текста
GREEN = (60, 240, 100)   # зелёный цвет для LED/активной кнопки
RED = (255, 90, 70)      # красный цвет включённого сегмента
SEG_OFF = (45, 45, 50)   # цвет выключенного сегмента


def draw_digit(screen, x, y, mask):
    # Координаты и размеры семи сегментов: (смещение x, смещение y, ширина, высота).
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
        color = RED if mask & (1 << j) else SEG_OFF  # цвет сегмента зависит от бита маски
        pygame.draw.rect(screen, color, (x + dx, y + dy, w, h))  # рисуем прямоугольник сегмента


def draw_screen(screen, font, small, led_on, button_down, best, last, segments, status):
    screen.fill(BG)  # очищаем окно цветом фона

    # Круг индикатора LED: зелёный при led_on, серый иначе.
    pygame.draw.circle(screen, GREEN if led_on else (60, 65, 70), (400, 45), 30)  # рисуем LED
    screen.blit(small.render("LED", True, DIM), (385, 80))  # подпись LED под кругом

    # Значение best и последний результат.
    best_text = "----" if best == BEST_NONE else f"BEST: {best} us"  # текст лучшего результата
    last_text = "" if last is None else f"LAST: {last} us"  # текст последнего результата
    screen.blit(font.render(best_text, True, FG), (30, 16))  # выводим best в левом верхнем углу
    if last_text:  # если последний результат есть
        screen.blit(small.render(last_text, True, DIM), (30, 50))  # выводим его под best

    # Индикатор нажатой клавиши.
    key_color = GREEN if button_down else (60, 65, 70)  # цвет рамки индикатора SPACE
    pygame.draw.rect(screen, key_color, (700, 14, 110, 38), border_radius=6)  # рисуем индикатор SPACE
    screen.blit(small.render("SPACE", True, BG if button_down else FG), (721, 24))  # подпись SPACE

    # Восемь семисегментных разрядов, старший слева.
    for i in range(8):  # перебираем разряды от младшего к старшему
        x = 55 + (7 - i) * 78  # координата x: старший разряд слева
        mask = (segments >> (7 * i)) & 0x7F  # извлекаем 7-битную маску разряда i
        draw_digit(screen, x, 105, mask)  # рисуем цифру в позиции (x, 105)

    screen.blit(font.render(status, True, FG), (30, 245))  # выводим строку статуса внизу


@cocotb.test()  # помечаем функцию как тест cocotb
async def interactive(dut):
    pygame.init()  # инициализируем pygame
    screen = pygame.display.set_mode((840, 300))  # создаём окно 840x300
    pygame.display.set_caption("Reaction Tester")  # задаём заголовок окна
    font = pygame.font.SysFont("monospace", 26, bold=True)  # крупный шрифт для best/статуса
    small = pygame.font.SysFont("monospace", 18)  # мелкий шрифт для подписей

    dut.rst.value = 1  # подаём активный сброс
    dut.button.value = 0  # кнопка отпущена
    for _ in range(5):  # держим сброс 5 чанков (5 мс модельного времени)
        await Timer(CHUNK_US, units="us")  # ждём 1 мс модельного времени
    dut.rst.value = 0  # снимаем сброс

    key_down = False  # физически ли сейчас нажата SPACE
    press_pending = False  # было ли короткое нажатие, которое нужно доставить в SoC
    last_draw = 0.0  # время последней отрисовки (monotonic)
    last_result = None  # последний измеренный результат
    last_capture = None  # предыдущее значение capture для детектирования нового результата
    running = True  # флаг продолжения главного цикла

    auto_state = "wait_start"  # начальное состояние автотеста
    auto_wait = 0  # счётчик чанков в текущем состоянии автотеста
    auto_best = None  # зафиксированный автотестом best
    auto_fail = None  # текст ошибки автотеста
    auto_led_seen = False  # был ли замечен включённый LED в автотесте

    try:
        while running:  # главный цикл интерактивного моста
            if AUTOTEST:  # выполнение автоматического сценария
                if auto_state == "wait_start":  # ждём пару чанков после старта
                    if auto_wait >= 2:  # прошло достаточно времени
                        pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=pygame.K_SPACE))  # нажимаем SPACE
                        auto_state = "down0"  # переходим к удержанию нажатия
                        auto_wait = 0  # сбрасываем счётчик
                elif auto_state == "down0":  # удерживаем SPACE один чанк
                    if auto_wait >= 1:  # прошёл один чанк
                        pygame.event.post(pygame.event.Event(pygame.KEYUP, key=pygame.K_SPACE))  # отпускаем SPACE
                        auto_state = "wait_led"  # ждём включения LED
                        auto_wait = 0  # сбрасываем счётчик
                elif auto_state == "wait_led":  # ожидание LED после случайной задержки
                    if int(dut.led.value):  # LED загорелся
                        auto_led_seen = True  # запоминаем факт включения LED
                        auto_state = "led_on"  # переходим к измерению реакции
                        auto_wait = 0  # сбрасываем счётчик
                    elif auto_wait > 3000:  # прошло больше 3 с модельного времени
                        auto_fail = "LED не загорелся за 3 с модельного времени"  # фиксируем ошибку
                        running = False  # завершаем цикл
                elif auto_state == "led_on":  # ждём 10 мс после включения LED
                    if auto_wait >= 10:  # прошло 10 чанков
                        pygame.event.post(pygame.event.Event(pygame.KEYDOWN, key=pygame.K_SPACE))  # нажимаем SPACE
                        auto_state = "down1"  # переходим к удержанию
                        auto_wait = 0  # сбрасываем счётчик
                elif auto_state == "down1":  # удерживаем SPACE один чанк
                    if auto_wait >= 1:  # прошёл чанк
                        pygame.event.post(pygame.event.Event(pygame.KEYUP, key=pygame.K_SPACE))  # отпускаем SPACE
                        auto_state = "wait_best"  # ждём обновления best
                        auto_wait = 0  # сбрасываем счётчик
                elif auto_state == "wait_best":  # ожидание результата
                    best_now = int(dut.best.value)  # читаем текущий best
                    if best_now != BEST_NONE:  # best обновился
                        auto_best = best_now  # запоминаем результат
                        auto_state = "wait_segments"  # ждём обновления индикатора
                        auto_wait = 0  # сбрасываем счётчик
                    elif auto_wait > 1000:  # прошло больше 1 с
                        auto_fail = "best не обновился после реакции"  # фиксируем ошибку
                        running = False  # завершаем цикл
                elif auto_state == "wait_segments":  # ожидание семисегментного вывода
                    if int(dut.segments.value) != 0:  # сегменты обновились
                        running = False  # завершаем автотест
                    elif auto_wait > 20:  # прошло больше 20 чанков
                        auto_fail = "segments не обновились после best"  # фиксируем ошибку
                        running = False  # завершаем цикл

            for event in pygame.event.get():  # обрабатываем все события окна
                if event.type == pygame.QUIT:  # пользователь закрыл окно
                    running = False  # завершаем цикл
                elif event.type == pygame.KEYDOWN:  # нажатие клавиши
                    if event.key == pygame.K_ESCAPE:  # нажата Escape
                        running = False  # завершаем цикл
                    elif event.key == pygame.K_SPACE and not key_down:  # первое нажатие SPACE
                        key_down = True  # запоминаем, что клавиша нажата
                        press_pending = True  # запоминаем короткое нажатие для SoC
                elif event.type == pygame.KEYUP:  # отпускание клавиши
                    if event.key == pygame.K_SPACE:  # отпущена SPACE
                        key_down = False  # сбрасываем признак нажатия

            # Импульс длится минимум один чанк (1 мс), даже если KEYUP
            # пришёл в той же пачке событий, что и KEYDOWN.
            if press_pending or key_down:  # кнопка должна быть нажата
                dut.button.value = 1  # подаём 1 на вход кнопки
                press_pending = False  # короткое нажатие уже передано
            else:  # кнопка отпущена
                dut.button.value = 0  # подаём 0 на вход кнопки

            await Timer(CHUNK_US, units="us")  # ждём 1 мс модельного времени

            if AUTOTEST:  # в автотесте считаем пройденные чанки
                auto_wait += 1  # увеличиваем счётчик ожидания

            led_on = int(dut.led.value)  # читаем состояние LED
            valid = int(dut.u_soc.valid.value)  # читаем флаг захвата реакции
            capture = int(dut.u_soc.capture.value)  # читаем захваченное время
            best = int(dut.best.value)  # читаем лучший результат
            segments = int(dut.segments.value)  # читаем семисегментный вывод

            if valid and not led_on and capture != last_capture:  # появился новый результат
                last_capture = capture  # запоминаем время захвата
                last_result = capture  # обновляем последний результат для окна

            if not AUTOTEST:  # отрисовка только в интерактивном режиме
                now = time.monotonic()  # текущее монотонное время
                if now - last_draw >= 1.0 / 30.0:  # не чаще 30 кадров в секунду
                    last_draw = now  # запоминаем время кадра
                    if led_on:  # LED горит — ждём реакцию
                        status = "LED ON - tap SPACE now!"  # текст статуса
                    elif best == BEST_NONE:  # результат ещё не получен
                        status = "Tap SPACE (press & release) to start"  # подсказка старта
                    else:  # результат уже есть
                        status = "Tap SPACE (press & release) for a new round"  # подсказка нового раунда
                    if best == BEST_NONE and last_result is None:  # окно только что открыто
                        status += "  (click window first)"  # подсказка про фокус окна
                    draw_screen(screen, font, small, led_on, key_down, best, last_result,
                                segments, status)  # рисуем весь интерфейс
                    pygame.display.flip()  # показываем буфер на экране

        if AUTOTEST:  # проверки после завершения автотеста
            if auto_fail is not None:  # была зафиксирована ошибка
                raise AssertionError(auto_fail)  # роняем тест с текстом ошибки
            if not auto_led_seen or auto_best is None:  # не дошли до результата
                raise AssertionError("автотест не дошёл до результата")  # роняем тест
            if auto_best <= 0 or auto_best >= 100000:  # результат вне разумного диапазона
                raise AssertionError(f"неправдоподобный best={auto_best}")  # роняем тест
            value = int(dut.best.value)  # повторно читаем best
            if value != auto_best:  # best не должен меняться после фиксации
                raise AssertionError(f"best изменился: {value} != {auto_best}")  # роняем тест
            if int(dut.segments.value) == 0:  # индикатор должен быть ненулевым
                raise AssertionError("segments не обновились")  # роняем тест
            cocotb.log.info("PASS auto interactive: best=%d us, segments=%x",
                            auto_best, int(dut.segments.value))  # печатаем PASS в лог
    finally:
        pygame.quit()  # закрываем pygame при любом завершении
