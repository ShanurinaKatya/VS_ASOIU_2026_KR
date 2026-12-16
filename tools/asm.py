#!/usr/bin/env python3
# Ассемблер для процессорного ядра kurBC (вариант Morse Code Generator).
"""Ассемблер для процессорного ядра kurBC (вариант Morse Code Generator).

Поддерживает:
  * метки (label:), комментарии (; // #), пустые строки;
  * директивы .text, .data, .org, .word, .str, .equ;
  * выражения: числа (10/0x/0b), символы 'A', метки, + - * // %% << >> & | ^;
  * проверки диапазонов и неизвестных символов.

Выход:
  * prog.hex   — ROM-образ для $readmemh (32-битные слова);
  * ram.hex    — RAM-образ для $readmemh (16-битные слова, с @addr);
  * listing.txt — листинг с адресами, hex, binary и исходной мнемоникой.
"""

import argparse  # разбор аргументов командной строки
import ast       # разбор выражений операндов через AST Python
import re        # регулярные выражения для разбора синтаксиса
import sys       # стандартный вывод ошибок и код возврата
from pathlib import Path  # удобная работа с путями к файлам

# Таблица кодов операций: мнемоника -> 5-битный opcode
OPCODES = {
    "NOP":   0,   # 0 — пустая операция
    "LI":    1,   # 1 — загрузка непосредственного значения
    "CMPI":  2,   # 2 — сравнение с непосредственным значением
    "ADD":   3,   # 3 — сложение
    "SHL":   4,   # 4 — сдвиг влево
    "SHR":   5,   # 5 — сдвиг вправо
    "CMP":   6,   # 6 — сравнение регистров
    "SUB":   7,   # 7 — вычитание
    "AND":   8,   # 8 — побитовое И
    "OR":    9,   # 9 — побитовое ИЛИ
    "XOR":   10,  # 10 — побитовое исключающее ИЛИ
    "NOT":   11,  # 11 — побитовое НЕ
    "LOAD":  12,  # 12 — чтение из памяти
    "STORE": 13,  # 13 — запись в память
    "BZ":    14,  # 14 — переход при Z=1
    "BNE":   15,  # 15 — переход при Z=0
    "BLT":   16,  # 16 — переход при LT=1
    "BGE":   17,  # 17 — переход при LT=0
    "JUMP":  18,  # 18 — безусловный переход
    "WAIT":  19,  # 19 — ожидание заданного числа тактов
    "HALT":  20,  # 20 — остановка процессора
}

# Мнемоники R-типа: три регистровых операнда Rd, Rs, Rt
R_TYPE = {"ADD", "SHL", "SHR", "SUB", "AND", "OR", "XOR"}
# Мнемоники инструкций перехода с одним абсолютным адресом/меткой
BRANCHES = {"BZ", "BNE", "BLT", "BGE", "JUMP"}


# Исключение ассемблера с сообщением об ошибке разбора/кодирования
class AsmError(Exception):
    # Класс не добавляет полей: сообщение хранится в Exception
    pass


# Удаляет комментарий из строки исходника, сохраняя строковые литералы
def strip_comment(line: str) -> str:
    """Удаляет комментарий, не трогая содержимое строковых литералов."""
    out = []          # накопленные символы кода без комментария
    in_str = False    # признак нахождения внутри строкового литерала
    escaped = False   # признак экранированного предыдущего символа
    i = 0             # индекс текущего символа в строке
    # Проходим строку по символам слева направо
    while i < len(line):
        # Текущий обрабатываемый символ
        ch = line[i]
        # Внутри строки комментарии не распознаются
        if in_str:
            # Копируем символ строки в результат
            out.append(ch)
            # Обрабатываем экранирование внутри строки
            if escaped:
                # Предыдущий символ был обратной косой чертой
                escaped = False
            # Начало escape-последовательности
            elif ch == "\\":
                escaped = True
            # Закрывающая кавычка завершает строку
            elif ch == '"':
                in_str = False
            # Переходим к следующему символу
            i += 1
            # Продолжаем цикл без проверки комментариев
            continue
        # Открывающая кавычка начинает строковый литерал
        if ch == '"':
            in_str = True
            # Сохраняем кавычку в результате
            out.append(ch)
            # Переходим к следующему символу
            i += 1
            # Продолжаем цикл
            continue
        # Точка с запятой начинает комментарий в стиле ассемблера
        if ch == ";":
            # Прекращаем разбор строки
            break
        # Символ # также начинает комментарий
        if ch == "#":
            # Прекращаем разбор строки
            break
        # Два слеша подряд начинают комментарий в стиле C
        if ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
            # Прекращаем разбор строки
            break
        # Обычный символ кода сохраняем
        out.append(ch)
        # Переходим к следующему символу
        i += 1
    # Склеиваем код и удаляем ведущие/хвостовые пробелы
    return "".join(out).strip()


# Разделяет строку операндов по запятым верхнего уровня
def split_operands(text: str):
    """Разделяет операнды по запятым вне строк и квадратных скобок."""
    # Пустая строка операндов даёт пустой список
    if not text.strip():
        return []
    parts = []        # уже выделенные операнды
    cur = []          # символы текущего операнда
    depth = 0         # глубина вложенности квадратных скобок
    in_str = False    # признак нахождения внутри строки
    escaped = False   # признак экранированного символа строки
    # Проходим по каждому символу строки операндов
    for ch in text:
        # Внутри строки запятые и скобки не разделяют операнды
        if in_str:
            # Добавляем символ строки в текущий операнд
            cur.append(ch)
            # Обрабатываем escape-последовательность
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            # Переходим к следующему символу
            continue
        # Открывающая кавычка начинает строку
        if ch == '"':
            in_str = True
            cur.append(ch)
        # Открывающая скобка увеличивает глубину вложенности
        elif ch == "[":
            depth += 1
            cur.append(ch)
        # Закрывающая скобка уменьшает глубину вложенности
        elif ch == "]":
            depth -= 1
            cur.append(ch)
        # Запятая вне строк и скобок завершает текущий операнд
        elif ch == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
        # Любой другой символ добавляется в текущий операнд
        else:
            cur.append(ch)
    # Добавляем последний операнд, если он непустой
    if cur:
        parts.append("".join(cur).strip())
    # Возвращаем список операндов
    return parts


# Регулярное выражение для символьного литерала вида 'A' или '\n'
CHAR_RE = re.compile(r"'(\\.|[^'\\])'")


# Заменяет символьные литералы в выражении на их числовые коды
def replace_char_literals(expr: str) -> str:
    # Внутренняя функция замены для одной найденной последовательности
    def repl(m):
        # Содержимое между одинарными кавычками
        s = m.group(1)
        # Таблица escape-последовательностей -> числовые значения
        escapes = {"n": 10, "t": 9, "r": 13, "0": 0, "\\": 92, "'": 39, '"': 34}
        # Если литерал начинается с обратной косой черты
        if s.startswith("\\"):
            # Берём код из таблицы или код второго символа по умолчанию
            return str(escapes.get(s[1], ord(s[1])))
        # Для обычного символа возвращаем его ASCII-код
        return str(ord(s))

    # Заменяем все символьные литералы в выражении
    return CHAR_RE.sub(repl, expr)


# Вычислитель выражений операндов с поддержкой меток и констант
class Evaluator:
    # Сохраняем словарь символов (метки и .equ-константы)
    def __init__(self, symbols):
        self.symbols = symbols

    # Вычисляет строковое выражение с учётом известных символов
    def eval(self, expr: str, where: str):
        # Сначала заменяем символьные литералы на числа
        expr = replace_char_literals(expr.strip())
        # Пустое выражение недопустимо
        if not expr:
            raise AsmError(f"{where}: пустое выражение")
        # Разбираем выражение в AST Python
        try:
            tree = ast.parse(expr, mode="eval")
        # Преобразуем синтаксическую ошибку в ошибку ассемблера
        except SyntaxError as exc:
            raise AsmError(f"{where}: синтаксическая ошибка в выражении '{expr}': {exc}")
        # Вычисляем корневое выражение
        try:
            return self._node(tree.body, where)
        # Неизвестный символ внутри выражения
        except KeyError as exc:
            raise AsmError(f"{where}: неизвестный символ {exc}")

    # Рекурсивно вычисляет узел AST и возвращает целое значение
    def _node(self, node, where):
        # Обёртка выражения: переходим к телу выражения
        if isinstance(node, ast.Expression):
            return self._node(node.body, where)
        # Целочисленная константа
        if isinstance(node, ast.Constant) and isinstance(node.value, int):
            return node.value
        # Имя символа (метка или .equ-константа)
        if isinstance(node, ast.Name):
            # Проверяем, что символ был объявлен
            if node.id not in self.symbols:
                raise AsmError(f"{where}: необъявленная метка/константа '{node.id}'")
            # Возвращаем значение символа
            return self.symbols[node.id]
        # Унарная операция
        if isinstance(node, ast.UnaryOp):
            # Вычисляем операнд унарной операции
            val = self._node(node.operand, where)
            # Унарный минус
            if isinstance(node.op, ast.USub):
                return -val
            # Унарный плюс
            if isinstance(node.op, ast.UAdd):
                return val
            # Побитовое отрицание
            if isinstance(node.op, ast.Invert):
                return ~val
            # Остальные унарные операции не поддерживаются
            raise AsmError(f"{where}: неподдерживаемая унарная операция")
        # Бинарная операция
        if isinstance(node, ast.BinOp):
            # Вычисляем левый операнд
            a = self._node(node.left, where)
            # Вычисляем правый операнд
            b = self._node(node.right, where)
            # Сложение
            if isinstance(node.op, ast.Add):
                return a + b
            # Вычитание
            if isinstance(node.op, ast.Sub):
                return a - b
            # Умножение
            if isinstance(node.op, ast.Mult):
                return a * b
            # Целочисленное деление
            if isinstance(node.op, ast.FloorDiv):
                return a // b
            # Остаток от деления
            if isinstance(node.op, ast.Mod):
                return a % b
            # Сдвиг влево
            if isinstance(node.op, ast.LShift):
                return a << b
            # Сдвиг вправо
            if isinstance(node.op, ast.RShift):
                return a >> b
            # Побитовое И
            if isinstance(node.op, ast.BitAnd):
                return a & b
            # Побитовое ИЛИ
            if isinstance(node.op, ast.BitOr):
                return a | b
            # Побитовое исключающее ИЛИ
            if isinstance(node.op, ast.BitXor):
                return a ^ b
            # Остальные бинарные операции не поддерживаются
            raise AsmError(f"{where}: неподдерживаемая бинарная операция")
        # Любые другие узлы AST не поддерживаются
        raise AsmError(f"{where}: неподдерживаемое выражение")


# Описание одного элемента программы: инструкции или слова данных
class Item:
    # Инициализирует поля элемента при первом проходе
    def __init__(self, section, addr, kind, text, line_no, operands=None):
        self.section = section    # секция .text или .data
        self.addr = addr          # адрес элемента в ROM или RAM
        self.kind = kind          # тип: instr, word или str
        self.text = text          # исходный текст строки для листинга
        self.line_no = line_no    # номер строки исходника для ошибок
        self.operands = operands or []  # список операндов
        self.word = None          # закодированное значение после второго прохода


# Разбирает строковый литерал с escape-последовательностями
def parse_string(token: str, where: str) -> str:
    # Убираем пробелы вокруг токена
    token = token.strip()
    # Проверяем наличие открывающей и закрывающей кавычек
    if len(token) < 2 or token[0] != '"' or token[-1] != '"':
        raise AsmError(f"{where}: ожидается строковый литерал")
    # Содержимое строки без кавычек
    body = token[1:-1]
    out = []          # накопленные символы строки
    i = 0             # индекс текущего символа
    # Таблица escape-последовательностей -> символы
    escapes = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}
    # Разбираем строку по символам
    while i < len(body):
        # Текущий символ
        ch = body[i]
        # Обработка escape-последовательности
        if ch == "\\":
            # Переходим к символу после обратной косой черты
            i += 1
            # Незавершённая escape-последовательность
            if i >= len(body):
                raise AsmError(f"{where}: незавершённая escape-последовательность")
            # Добавляем расшифрованный символ или сам символ по умолчанию
            out.append(escapes.get(body[i], body[i]))
        # Обычный символ строки
        else:
            out.append(ch)
        # Переходим к следующему символу
        i += 1
    # Возвращаем собранную строку
    return "".join(out)


# Разбирает имя регистра R0..R7 и возвращает его номер
def parse_reg(token: str, where: str) -> int:
    # Ищем полное совпадение с шаблоном R0..R7 (регистр не зависит от регистра букв)
    m = re.fullmatch(r"[rR]([0-7])", token.strip())
    # Если формат неверный — сообщаем об ошибке
    if not m:
        raise AsmError(f"{where}: ожидается регистр R0..R7, получено '{token}'")
    # Возвращаем номер регистра как целое число
    return int(m.group(1))


# Разбирает операнд памяти: [Rs] или просто Rs (обращения к памяти)
def parse_mem_operand(token: str, where: str) -> int:
    # Убираем пробелы вокруг токена
    token = token.strip()
    # Проверяем форму со скобками [Rs] и пробелами внутри
    m = re.fullmatch(r"\[\s*([rR][0-7])\s*\]", token)
    # Если скобки есть — извлекаем регистр из группы
    if m:
        return parse_reg(m.group(1), where)
    # Иначе допускаем запись без скобок — просто имя регистра
    return parse_reg(token, where)


# Кодирует инструкцию в 32-битное машинное слово
def encode(op, rd=0, rs=0, rt=0, imm=0) -> int:
    # Поля: op[31:27], rd[26:24], rs[23:21], rt[20:18], imm[17:0]
    return ((op & 0x1F) << 27) | ((rd & 0x7) << 24) | \
           ((rs & 0x7) << 21) | ((rt & 0x7) << 18) | (imm & 0x3FFFF)


# Кодирует одну инструкцию по мнемонике и списку операндов
def encode_instruction(mnem, ops, ev, where):
    # Мнемоника нечувствительна к регистру
    mnem = mnem.upper()

    # NOP: без операндов
    if mnem == "NOP":
        if ops:
            raise AsmError(f"{where}: NOP не принимает операндов")
        return encode(OPCODES[mnem])

    # HALT: без операндов
    if mnem == "HALT":
        if ops:
            raise AsmError(f"{where}: HALT не принимает операндов")
        return encode(OPCODES[mnem])

    # LI Rd, imm18: загрузка непосредственного значения в регистр
    if mnem == "LI":
        if len(ops) != 2:
            raise AsmError(f"{where}: LI ожидает Rd, imm18")
        rd = parse_reg(ops[0], where)
        imm = ev.eval(ops[1], where)
        # Проверяем 18-битный знаковый/беззнаковый диапазон imm
        if not (-131072 <= imm <= 262143):
            raise AsmError(f"{where}: LI imm вне диапазона 18 бит: {imm}")
        return encode(OPCODES[mnem], rd=rd, imm=imm)

    # CMPI Rd, imm18: сравнение регистра с непосредственным значением
    if mnem == "CMPI":
        if len(ops) != 2:
            raise AsmError(f"{where}: CMPI ожидает Rd, imm18")
        rd = parse_reg(ops[0], where)
        imm = ev.eval(ops[1], where)
        # Проверяем 18-битный диапазон непосредственного значения
        if not (-131072 <= imm <= 262143):
            raise AsmError(f"{where}: CMPI imm вне диапазона 18 бит: {imm}")
        return encode(OPCODES[mnem], rd=rd, imm=imm)

    # R-тип: Rd, Rs, Rt
    if mnem in R_TYPE:
        if len(ops) != 3:
            raise AsmError(f"{where}: {mnem} ожидает Rd, Rs, Rt")
        rd = parse_reg(ops[0], where)
        rs = parse_reg(ops[1], where)
        rt = parse_reg(ops[2], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=rt)

    # NOT Rd, Rs: унарное побитовое отрицание
    if mnem == "NOT":
        if len(ops) != 2:
            raise AsmError(f"{where}: NOT ожидает Rd, Rs")
        rd = parse_reg(ops[0], where)
        rs = parse_reg(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0)

    # CMP: допускается форма Rs, Rt или Rd, Rs, Rt
    if mnem == "CMP":
        if len(ops) == 2:
            rs = parse_reg(ops[0], where)
            rt = parse_reg(ops[1], where)
            return encode(OPCODES[mnem], rd=0, rs=rs, rt=rt)
        if len(ops) == 3:
            rd = parse_reg(ops[0], where)
            rs = parse_reg(ops[1], where)
            rt = parse_reg(ops[2], where)
            return encode(OPCODES[mnem], rd=rd, rs=rs, rt=rt)
        raise AsmError(f"{where}: CMP ожидает Rs, Rt (или Rd, Rs, Rt)")

    # LOAD Rd, [Rs]: чтение слова из памяти по адресу в Rs
    if mnem == "LOAD":
        if len(ops) != 2:
            raise AsmError(f"{where}: LOAD ожидает Rd, [Rs]")
        rd = parse_reg(ops[0], where)
        rs = parse_mem_operand(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)

    # STORE Rd, [Rs]: запись значения Rd в память по адресу в Rs
    if mnem == "STORE":
        if len(ops) != 2:
            raise AsmError(f"{where}: STORE ожидает Rd, [Rs]")
        rd = parse_reg(ops[0], where)
        rs = parse_mem_operand(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)

    # Переходы: один абсолютный адрес/метка в imm18
    if mnem in BRANCHES:
        if len(ops) != 1:
            raise AsmError(f"{where}: {mnem} ожидает абсолютный адрес/метку")
        target = ev.eval(ops[0], where)
        # Адрес должен помещаться в 9-битное адресное пространство ROM
        if not (0 <= target <= 511):
            raise AsmError(f"{where}: адрес {target} вне ROM (0..511)")
        return encode(OPCODES[mnem], imm=target)

    # WAIT imm18: число тактов ожидания
    if mnem == "WAIT":
        if len(ops) != 1:
            raise AsmError(f"{where}: WAIT ожидает imm18")
        count = ev.eval(ops[0], where)
        # Число тактов должно помещаться в 18-битное беззнаковое поле
        if not (0 <= count <= 262143):
            raise AsmError(f"{where}: WAIT вне диапазона 18 бит: {count}")
        return encode(OPCODES[mnem], imm=count)

    # Неизвестная мнемоника
    raise AsmError(f"{where}: неизвестная мнемоника '{mnem}'")


# Двухпроходный ассемблер: первый проход считает адреса, второй кодирует
class Assembler:
    # Инициализация пустого состояния ассемблера
    def __init__(self):
        self.symbols = {}      # таблица символов: имя -> значение
        self.items = []        # список инструкций и элементов данных
        self.text_addr = 0     # текущий адрес в секции .text (ROM)
        self.data_addr = 0     # текущий адрес в секции .data (RAM)
        self.section = "text"  # текущая секция по умолчанию

    # Первый проход: разбор строк, объявление меток и директив, подсчёт адресов
    def first_pass(self, lines):
        # Вычислитель выражений использует таблицу символов
        ev = Evaluator(self.symbols)
        # Нумеруем строки исходника с единицы
        for line_no, raw in enumerate(lines, 1):
            # Удаляем комментарий и пробелы по краям
            line = strip_comment(raw)
            # Пустые строки пропускаем
            if not line:
                continue
            # Контекст для сообщений об ошибках
            where = f"строка {line_no}"

            # метки в начале строки (возможно несколько)
            # Разбираем одну или несколько меток вида name:
            while True:
                # Ищем метку в начале строки и остаток после неё
                m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*:\s*(.*)$", line)
                # Если метки нет — выходим из цикла
                if not m:
                    break
                # Имя метки
                name = m.group(1)
                # Повторное объявление метки — ошибка
                if name in self.symbols:
                    raise AsmError(f"{where}: повторное объявление '{name}'")
                # Значение метки — текущий адрес соответствующей секции
                addr = self.text_addr if self.section == "text" else self.data_addr
                # Сохраняем метку в таблице символов
                self.symbols[name] = addr
                # Остаток строки после метки обрабатываем дальше
                line = m.group(2).strip()

            # Если после меток ничего нет — строка обработана
            if not line:
                continue

            # Строки, начинающиеся с точки, являются директивами
            if line.startswith("."):
                # директива
                # Разделяем директиву и её аргументы
                parts = line.split(None, 1)
                # Имя директивы приводим к нижнему регистру
                directive = parts[0].lower()
                # Аргументы директивы (если есть)
                rest = parts[1].strip() if len(parts) > 1 else ""

                # .text: переключение на секцию кода
                if directive == ".text":
                    if rest:
                        raise AsmError(f"{where}: .text не принимает аргументов")
                    self.section = "text"
                # .data: переключение на секцию данных
                elif directive == ".data":
                    if rest:
                        raise AsmError(f"{where}: .data не принимает аргументов")
                    self.section = "data"
                # .org: установка текущего адреса в выбранной секции
                elif directive == ".org":
                    val = ev.eval(rest, where)
                    # В секции .text адрес должен быть в пределах ROM
                    if self.section == "text":
                        if not (0 <= val <= 511):
                            raise AsmError(f"{where}: .org вне ROM: {val}")
                        self.text_addr = val
                    # В секции .data адрес должен быть в пределах RAM
                    else:
                        if not (0 <= val <= 0xEF):
                            raise AsmError(f"{where}: .org вне RAM (0x00..0xEF): {val}")
                        self.data_addr = val
                # .equ: объявление именованной константы
                elif directive == ".equ":
                    # Ожидаем формат NAME, value
                    m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*,\s*(.+)$", rest)
                    if not m:
                        raise AsmError(f"{where}: формат .equ NAME, value")
                    name, expr = m.group(1), m.group(2)
                    # Константа не должна конфликтовать с существующим символом
                    if name in self.symbols:
                        raise AsmError(f"{where}: повторное объявление '{name}'")
                    # Вычисляем и сохраняем значение константы
                    self.symbols[name] = ev.eval(expr, where)
                # .word: размещение 16-битных слов в .data
                elif directive == ".word":
                    exprs = split_operands(rest)
                    if not exprs:
                        raise AsmError(f"{where}: .word требует аргументов")
                    # .word разрешён только в секции данных
                    if self.section != "data":
                        raise AsmError(f"{where}: .word допустим только в .data")
                    # Каждое выражение становится отдельным словом
                    for expr in exprs:
                        item = Item("data", self.data_addr, "word", line, line_no, [expr])
                        self.items.append(item)
                        self.data_addr += 1
                # .str: размещение строки как последовательности 16-битных символов
                elif directive == ".str":
                    # .str разрешён только в секции данных
                    if self.section != "data":
                        raise AsmError(f"{where}: .str допустим только в .data")
                    s = parse_string(rest, where)
                    # Каждый символ строки кодируется отдельным словом
                    for ch in s:
                        item = Item("data", self.data_addr, "str", line, line_no, [ord(ch)])
                        self.items.append(item)
                        self.data_addr += 1
                # Неизвестная директива
                else:
                    raise AsmError(f"{where}: неизвестная директива '{directive}'")
                # Директива обработана, переходим к следующей строке
                continue

            # инструкция
            # Первое слово строки — мнемоника инструкции
            parts = line.split(None, 1)
            mnem = parts[0]
            # Операнды инструкции (если есть)
            ops = split_operands(parts[1]) if len(parts) > 1 else []
            # Инструкции допустимы только в секции .text
            if self.section != "text":
                raise AsmError(f"{where}: инструкция вне .text")
            # Создаём элемент инструкции с текущим адресом ROM
            item = Item("text", self.text_addr, "instr", line, line_no, ops)
            item.kind = "instr"
            item.mnem = mnem
            self.items.append(item)
            self.text_addr += 1

    # Второй проход: кодирование инструкций и данных с учётом всех меток
    def second_pass(self):
        # Вычислитель видит все символы, объявленные на первом проходе
        ev = Evaluator(self.symbols)
        # Проходим по всем элементам программы
        for item in self.items:
            # Контекст ошибки — номер исходной строки элемента
            where = f"строка {item.line_no}"
            # Кодируем инструкцию
            if item.kind == "instr":
                item.word = encode_instruction(item.mnem, item.operands, ev, where)
            # Кодируем слово данных
            elif item.kind == "word":
                val = ev.eval(item.operands[0], where)
                # Проверяем 16-битный диапазон (знаковый или беззнаковый)
                if not (-32768 <= val <= 65535):
                    raise AsmError(f"{where}: .word вне диапазона 16 бит: {val}")
                item.word = val & 0xFFFF
            # Кодируем символ строки как 16-битное значение
            elif item.kind == "str":
                item.word = item.operands[0] & 0xFFFF

    # Записывает ROM, RAM и листинг в указанные файлы
    def write(self, rom_path, ram_path, listing_path):
        # Отдельные списки элементов кода и данных
        text_items = [it for it in self.items if it.section == "text"]
        data_items = [it for it in self.items if it.section == "data"]

        # ROM: последовательно от 0 до максимального адреса, пропуски — NOP.
        # Максимальный адрес среди инструкций (или -1, если инструкций нет)
        max_addr = max((it.addr for it in text_items), default=-1)
        # Инициализируем ROM нулями (NOP) нужной длины
        rom = [0] * (max_addr + 1)
        # Раскладываем закодированные инструкции по их адресам
        for it in text_items:
            rom[it.addr] = it.word
        # Записываем ROM-образ в hex-файл (по 8 hex-цифр в строке)
        with open(rom_path, "w", encoding="utf-8") as f:
            for word in rom:
                f.write(f"{word:08X}\n")

        # RAM: с адресными директивами @addr, чтобы поддержать .org 0x80.
        # Открываем файл RAM-образа на запись
        with open(ram_path, "w", encoding="utf-8") as f:
            prev = None  # адрес предыдущего записанного слова
            # Сортируем элементы данных по адресам
            for it in sorted(data_items, key=lambda x: x.addr):
                # Если адреса не подряд, выдаём директиву @addr
                if prev is None or it.addr != prev + 1:
                    f.write(f"@{it.addr:02X}\n")
                # Записываем 16-битное слово данных
                f.write(f"{it.word:04X}\n")
                prev = it.addr

        # Листинг
        # Открываем файл листинга на запись
        with open(listing_path, "w", encoding="utf-8") as f:
            # Заголовок таблицы инструкций
            f.write("addr  hex       binary                            mnemonic\n")
            f.write("----  --------  --------------------------------  ------------------------------\n")
            # Выводим все инструкции в порядке возрастания адресов
            for it in sorted(text_items, key=lambda x: x.addr):
                f.write(f"{it.addr:04X}  {it.word:08X}  {it.word:032b}  {it.text}\n")
            # Если есть данные, выводим отдельную таблицу .data
            if data_items:
                f.write("\n.data\n")
                f.write("addr  hex   source\n")
                f.write("----  ----  ------------------------------\n")
                # Выводим элементы данных в порядке возрастания адресов
                for it in sorted(data_items, key=lambda x: x.addr):
                    f.write(f"{it.addr:04X}  {it.word:04X}  {it.text}\n")

        # Возвращаем число слов ROM для итогового сообщения
        return len(rom)


# Точка входа командной строки ассемблера
def main():
    # Создаём парсер аргументов командной строки
    ap = argparse.ArgumentParser(description="Ассемблер kurBC (Morse Code Generator)")
    # Позиционный аргумент — исходный файл ассемблера
    ap.add_argument("source", help="исходный файл .asm")
    # Необязательный путь к выходному ROM-файлу
    ap.add_argument("-o", "--rom", help="выходной ROM-файл (по умолчанию <stem>.hex)")
    # Необязательный путь к выходному RAM-файлу
    ap.add_argument("--ram", help="выходной RAM-файл (по умолчанию ram.hex)")
    # Необязательный путь к выходному листингу
    ap.add_argument("--listing", help="выходной листинг (по умолчанию listing.txt)")
    # Разбираем переданные аргументы
    args = ap.parse_args()

    # Путь к исходному файлу
    src = Path(args.source)
    # Проверяем существование исходного файла
    if not src.exists():
        print(f"Ошибка: файл {src} не найден", file=sys.stderr)
        return 1

    # Выбираем путь ROM: из аргумента или рядом с исходником с расширением .hex
    rom_path = Path(args.rom) if args.rom else src.with_suffix(".hex")
    # Выбираем путь RAM: из аргумента или ram.hex в папке исходника
    ram_path = Path(args.ram) if args.ram else src.parent / "ram.hex"
    # Выбираем путь листинга: из аргумента или listing.txt в папке исходника
    listing_path = Path(args.listing) if args.listing else src.parent / "listing.txt"

    # Выполняем чтение, разбор, кодирование и запись файлов
    try:
        # Читаем исходник как UTF-8 и разделяем на строки
        lines = src.read_text(encoding="utf-8").splitlines()
        # Создаём экземпляр ассемблера
        asm = Assembler()
        # Первый проход: символы и адреса
        asm.first_pass(lines)
        # Второй проход: кодирование инструкций и данных
        asm.second_pass()
        # Записываем выходные файлы и получаем число слов ROM
        n = asm.write(rom_path, ram_path, listing_path)
    # Любая ошибка ассемблера выводится в stderr с кодом возврата 1
    except AsmError as exc:
        print(f"Ошибка ассемблера: {exc}", file=sys.stderr)
        return 1

    # Печатаем итоговое сообщение об успешной сборке
    print(f"OK: {src} -> {rom_path} ({n} слов), {ram_path}, {listing_path}")
    return 0


# Запуск main() только при непосредственном выполнении скрипта
if __name__ == "__main__":
    sys.exit(main())
