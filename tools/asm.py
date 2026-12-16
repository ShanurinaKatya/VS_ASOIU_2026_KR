#!/usr/bin/env python3
"""Ассемблер для процессорного ядра kurBC (вариант Reaction Tester).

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
import ast       # разбор арифметических выражений в AST
import re        # регулярные выражения для разбора синтаксиса
import sys       # вывод ошибок и код возврата
from pathlib import Path  # удобная работа с путями к файлам

# Таблица кодов операций: мнемоника -> 5-битный opcode.
OPCODES = {
    "NOP":    0,   # пустая операция
    "LI":     1,   # загрузка непосредственного значения
    "CMPI":   2,   # сравнение регистра с константой
    "ADD":    3,   # сложение
    "SHL":    4,   # сдвиг влево
    "SHR":    5,   # сдвиг вправо
    "CMP":    6,   # сравнение двух регистров
    "SUB":    7,   # вычитание
    "AND":    8,   # побитовое И
    "OR":     9,   # побитовое ИЛИ
    "XOR":    10,  # побитовое исключающее ИЛИ
    "NOT":    11,  # побитовое НЕ
    "LOAD":   12,  # чтение из памяти/MMIO
    "STORE":  13,  # запись в память/MMIO
    "BZ":     14,  # переход, если Z == 1
    "BNE":    15,  # переход, если Z == 0
    "BLT":    16,  # переход, если LT == 1
    "BGE":    17,  # переход, если LT == 0
    "JUMP":   18,  # безусловный переход
    "WAIT":   19,  # ожидание заданного числа тактов
    "HALT":   20,  # остановка процессора
    "HIGH_RES_TICK": 21,  # чтение захваченного таймера (кастомная инструкция)
}

R_TYPE = {"ADD", "SHL", "SHR", "SUB", "AND", "OR", "XOR"}  # инструкции формата Rd, Rs, Rt
BRANCHES = {"BZ", "BNE", "BLT", "BGE", "JUMP"}  # инструкции перехода с адресом в imm18


class AsmError(Exception):
    pass  # собственное исключение ассемблера для понятных сообщений об ошибках


def strip_comment(line: str) -> str:
    """Удаляет комментарий, не трогая содержимое строковых литералов."""
    out = []  # накопленный результат без комментария
    in_str = False  # флаг: находимся ли внутри строкового литерала
    escaped = False  # флаг: предыдущий символ был обратным слэшем
    i = 0  # индекс текущего символа
    while i < len(line):  # проходим строку посимвольно
        ch = line[i]  # текущий символ
        if in_str:  # внутри строки комментарии не распознаём
            out.append(ch)  # добавляем символ в результат
            if escaped:  # если был escape-символ
                escaped = False  # сбрасываем флаг escape
            elif ch == "\\":  # встретили обратный слэш
                escaped = True  # следующий символ экранирован
            elif ch == '"':  # встретили закрывающую кавычку
                in_str = False  # выходим из строки
            i += 1  # переходим к следующему символу
            continue  # возвращаемся к началу цикла
        if ch == '"':  # встретили открывающую кавычку
            in_str = True  # входим в строковый литерал
            out.append(ch)  # добавляем кавычку в результат
            i += 1  # переходим к следующему символу
            continue  # возвращаемся к началу цикла
        if ch == ";":  # комментарий начинается с ';'
            break  # отбрасываем остаток строки
        if ch == "#":  # комментарий начинается с '#'
            break  # отбрасываем остаток строки
        if ch == "/" and i + 1 < len(line) and line[i + 1] == "/":  # комментарий '//'
            break  # отбрасываем остаток строки
        out.append(ch)  # обычный символ добавляем в результат
        i += 1  # переходим к следующему символу
    return "".join(out).strip()  # склеиваем результат и убираем пробелы по краям


def split_operands(text: str):
    """Разделяет операнды по запятым вне строк и квадратных скобок."""
    if not text.strip():  # пустая строка операндов
        return []  # возвращаем пустой список
    parts = []  # список готовых операндов
    cur = []  # текущий накапливаемый операнд
    depth = 0  # глубина вложенности квадратных скобок
    in_str = False  # флаг нахождения внутри строки
    escaped = False  # флаг экранирования в строке
    for ch in text:  # проходим все символы строки операндов
        if in_str:  # внутри строкового литерала
            cur.append(ch)  # добавляем символ в текущий операнд
            if escaped:  # если предыдущий был обратным слэшем
                escaped = False  # сбрасываем escape
            elif ch == "\\":  # встретили обратный слэш
                escaped = True  # экранируем следующий символ
            elif ch == '"':  # встретили закрывающую кавычку
                in_str = False  # выходим из строки
            continue  # не проверяем разделители внутри строки
        if ch == '"':  # встретили открывающую кавычку
            in_str = True  # входим в строку
            cur.append(ch)  # добавляем кавычку в операнд
        elif ch == "[":  # открыли квадратную скобку
            depth += 1  # увеличиваем глубину
            cur.append(ch)  # добавляем скобку в операнд
        elif ch == "]":  # закрыли квадратную скобку
            depth -= 1  # уменьшаем глубину
            cur.append(ch)  # добавляем скобку в операнд
        elif ch == "," and depth == 0:  # запятая на верхнем уровне разделяет операнды
            parts.append("".join(cur).strip())  # сохраняем готовый операнд
            cur = []  # начинаем новый операнд
        else:  # обычный символ
            cur.append(ch)  # добавляем в текущий операнд
    if cur:  # остался последний операнд
        parts.append("".join(cur).strip())  # сохраняем его
    return parts  # возвращаем список операндов


CHAR_RE = re.compile(r"'(\\.|[^'\\])'")  # регулярное выражение для символьных литералов


def replace_char_literals(expr: str) -> str:
    def repl(m):
        s = m.group(1)  # содержимое между одинарными кавычками
        escapes = {"n": 10, "t": 9, "r": 13, "0": 0, "\\": 92, "'": 39, '"': 34}  # таблица escape-кодов
        if s.startswith("\\"):  # если встретилась escape-последовательность
            return str(escapes.get(s[1], ord(s[1])))  # возвращаем числовой код символа
        return str(ord(s))  # обычный символ заменяем его кодом

    return CHAR_RE.sub(repl, expr)  # заменяем все символьные литералы на числа


class Evaluator:
    def __init__(self, symbols):
        self.symbols = symbols  # таблица меток и констант для вычисления выражений

    def eval(self, expr: str, where: str):
        expr = replace_char_literals(expr.strip())  # убираем пробелы и заменяем 'A' на число
        if not expr:  # пустое выражение недопустимо
            raise AsmError(f"{where}: пустое выражение")  # сообщаем об ошибке
        try:
            tree = ast.parse(expr, mode="eval")  # разбираем выражение в синтаксическое дерево
        except SyntaxError as exc:  # ошибка синтаксиса выражения
            raise AsmError(f"{where}: синтаксическая ошибка в выражении '{expr}': {exc}")  # переводим в AsmError
        try:
            return self._node(tree.body, where)  # вычисляем дерево рекурсивно
        except KeyError as exc:  # неизвестный символ в выражении
            raise AsmError(f"{where}: неизвестный символ {exc}")  # сообщаем об ошибке

    def _node(self, node, where):
        if isinstance(node, ast.Expression):  # корневой узел выражения
            return self._node(node.body, where)  # переходим к телу выражения
        if isinstance(node, ast.Constant) and isinstance(node.value, int):  # целочисленная константа
            return node.value  # возвращаем её значение
        if isinstance(node, ast.Name):  # имя метки или константы
            if node.id not in self.symbols:  # символ не объявлен
                raise AsmError(f"{where}: необъявленная метка/константа '{node.id}'")  # ошибка
            return self.symbols[node.id]  # возвращаем значение символа
        if isinstance(node, ast.UnaryOp):  # унарная операция
            val = self._node(node.operand, where)  # вычисляем операнд
            if isinstance(node.op, ast.USub):  # унарный минус
                return -val  # меняем знак
            if isinstance(node.op, ast.UAdd):  # унарный плюс
                return val  # оставляем значение
            if isinstance(node.op, ast.Invert):  # побитовое НЕ
                return ~val  # инвертируем биты
            raise AsmError(f"{where}: неподдерживаемая унарная операция")  # остальные операции запрещены
        if isinstance(node, ast.BinOp):  # бинарная операция
            a = self._node(node.left, where)  # вычисляем левый операнд
            b = self._node(node.right, where)  # вычисляем правый операнд
            if isinstance(node.op, ast.Add):  # сложение
                return a + b  # возвращаем сумму
            if isinstance(node.op, ast.Sub):  # вычитание
                return a - b  # возвращаем разность
            if isinstance(node.op, ast.Mult):  # умножение
                return a * b  # возвращаем произведение
            if isinstance(node.op, ast.FloorDiv):  # целочисленное деление
                return a // b  # возвращаем частное
            if isinstance(node.op, ast.Mod):  # остаток от деления
                return a % b  # возвращаем остаток
            if isinstance(node.op, ast.LShift):  # сдвиг влево
                return a << b  # возвращаем сдвинутое значение
            if isinstance(node.op, ast.RShift):  # сдвиг вправо
                return a >> b  # возвращаем сдвинутое значение
            if isinstance(node.op, ast.BitAnd):  # побитовое И
                return a & b  # возвращаем результат
            if isinstance(node.op, ast.BitOr):  # побитовое ИЛИ
                return a | b  # возвращаем результат
            if isinstance(node.op, ast.BitXor):  # побитовое исключающее ИЛИ
                return a ^ b  # возвращаем результат
            raise AsmError(f"{where}: неподдерживаемая бинарная операция")  # остальные операции запрещены
        raise AsmError(f"{where}: неподдерживаемое выражение")  # неизвестный тип узла AST


class Item:
    def __init__(self, section, addr, kind, text, line_no, operands=None):
        self.section = section  # секция: "text" или "data"
        self.addr = addr  # адрес элемента в ROM или RAM
        self.kind = kind  # тип элемента: instr/word/str
        self.text = text  # исходный текст строки (для листинга)
        self.line_no = line_no  # номер строки в исходнике (для сообщений об ошибках)
        self.operands = operands or []  # список операндов инструкции/директивы
        self.word = None  # закодированное значение (заполняется во втором проходе)


def parse_string(token: str, where: str) -> str:
    token = token.strip()  # убираем окружающие пробелы
    if len(token) < 2 or token[0] != '"' or token[-1] != '"':  # проверяем наличие кавычек
        raise AsmError(f"{where}: ожидается строковый литерал")  # ошибка формата строки
    body = token[1:-1]  # содержимое строки без кавычек
    out = []  # результат разбора строки
    i = 0  # индекс текущего символа
    escapes = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}  # escape-таблица
    while i < len(body):  # проходим строку посимвольно
        ch = body[i]  # текущий символ
        if ch == "\\":  # встретили escape-последовательность
            i += 1  # переходим к экранированному символу
            if i >= len(body):  # строка оборвалась после обратного слэша
                raise AsmError(f"{where}: незавершённая escape-последовательность")  # ошибка
            out.append(escapes.get(body[i], body[i]))  # добавляем раскодированный символ
        else:  # обычный символ
            out.append(ch)  # добавляем его в результат
        i += 1  # переходим к следующему символу
    return "".join(out)  # возвращаем раскодированную строку


def parse_reg(token: str, where: str) -> int:
    m = re.fullmatch(r"[rR]([0-7])", token.strip())  # ищем имя регистра R0..R7
    if not m:  # имя не соответствует формату
        raise AsmError(f"{where}: ожидается регистр R0..R7, получено '{token}'")  # ошибка
    return int(m.group(1))  # возвращаем номер регистра


def parse_mem_operand(token: str, where: str) -> int:
    token = token.strip()  # убираем пробелы
    m = re.fullmatch(r"\[\s*([rR][0-7])\s*\]", token)  # проверяем формат [Rs]
    if m:  # если есть квадратные скобки
        return parse_reg(m.group(1), where)  # возвращаем номер регистра внутри скобок
    return parse_reg(token, where)  # иначе допускаем запись без скобок


def encode(op, rd=0, rs=0, rt=0, imm=0) -> int:
    # Собираем 32-битную инструкцию из полей: op[31:27], rd[26:24], rs[23:21], rt[20:18], imm[17:0].
    return (
        ((op & 0x1F) << 27) |   # поле opcode в битах 31..27
        ((rd & 0x7) << 24) |    # поле rd в битах 26..24
        ((rs & 0x7) << 21) |    # поле rs в битах 23..21
        ((rt & 0x7) << 18) |    # поле rt в битах 20..18
        (imm & 0x3FFFF)         # поле imm18 в битах 17..0
    )


def encode_instruction(mnem, ops, ev, where):
    mnem = mnem.upper()  # мнемонику сравниваем без учёта регистра

    if mnem == "HIGH_RES_TICK":  # кастомная инструкция чтения захваченного таймера
        if len(ops) != 1:  # должен быть ровно один операнд Rd
            raise AsmError(f"{where}: HIGH_RES_TICK Rd")  # ошибка числа операндов
        return encode(21, rd=parse_reg(ops[0], where))  # кодируем opcode 21 и Rd

    if mnem == "NOP":  # инструкция NOP
        if ops:  # операнды не допускаются
            raise AsmError(f"{where}: NOP не принимает операндов")  # ошибка
        return encode(OPCODES[mnem])  # кодируем NOP без полей

    if mnem == "HALT":  # инструкция HALT
        if ops:  # операнды не допускаются
            raise AsmError(f"{where}: HALT не принимает операндов")  # ошибка
        return encode(OPCODES[mnem])  # кодируем HALT без полей

    if mnem == "LI":  # загрузка константы
        if len(ops) != 2:  # ожидаем Rd, imm18
            raise AsmError(f"{where}: LI ожидает Rd, imm18")  # ошибка
        rd = parse_reg(ops[0], where)  # разбираем регистр назначения
        imm = ev.eval(ops[1], where)  # вычисляем непосредственное значение
        if not (-131072 <= imm <= 262143):  # проверяем диапазон 18 бит
            raise AsmError(f"{where}: LI imm вне диапазона 18 бит: {imm}")  # ошибка
        return encode(OPCODES[mnem], rd=rd, imm=imm)  # кодируем инструкцию

    if mnem == "CMPI":  # сравнение с константой
        if len(ops) != 2:  # ожидаем Rd, imm18
            raise AsmError(f"{where}: CMPI ожидает Rd, imm18")  # ошибка
        rd = parse_reg(ops[0], where)  # разбираем регистр
        imm = ev.eval(ops[1], where)  # вычисляем константу
        if not (-131072 <= imm <= 262143):  # проверяем диапазон 18 бит
            raise AsmError(f"{where}: CMPI imm вне диапазона 18 бит: {imm}")  # ошибка
        return encode(OPCODES[mnem], rd=rd, imm=imm)  # кодируем инструкцию

    if mnem in R_TYPE:  # инструкции формата Rd, Rs, Rt
        if len(ops) != 3:  # должно быть три операнда
            raise AsmError(f"{where}: {mnem} ожидает Rd, Rs, Rt")  # ошибка
        rd = parse_reg(ops[0], where)  # регистр назначения
        rs = parse_reg(ops[1], where)  # первый исходный регистр
        rt = parse_reg(ops[2], where)  # второй исходный регистр
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=rt)  # кодируем инструкцию

    if mnem == "NOT":  # побитовое НЕ
        if len(ops) != 2:  # ожидаем Rd, Rs
            raise AsmError(f"{where}: NOT ожидает Rd, Rs")  # ошибка
        rd = parse_reg(ops[0], where)  # регистр назначения
        rs = parse_reg(ops[1], where)  # исходный регистр
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0)  # кодируем с rt=0

    if mnem == "CMP":  # сравнение регистров
        if len(ops) == 2:  # допускаем форму CMP Rs, Rt
            rs = parse_reg(ops[0], where)  # первый сравниваемый регистр
            rt = parse_reg(ops[1], where)  # второй сравниваемый регистр
            return encode(OPCODES[mnem], rd=0, rs=rs, rt=rt)  # кодируем с rd=0
        if len(ops) == 3:  # допускаем форму CMP Rd, Rs, Rt
            rd = parse_reg(ops[0], where)  # регистр Rd
            rs = parse_reg(ops[1], where)  # первый регистр
            rt = parse_reg(ops[2], where)  # второй регистр
            return encode(OPCODES[mnem], rd=rd, rs=rs, rt=rt)  # кодируем с rd
        raise AsmError(f"{where}: CMP ожидает Rs, Rt (или Rd, Rs, Rt)")  # ошибка числа операндов

    if mnem == "LOAD":  # чтение из памяти
        if len(ops) != 2:  # ожидаем Rd, [Rs]
            raise AsmError(f"{where}: LOAD ожидает Rd, [Rs]")  # ошибка
        rd = parse_reg(ops[0], where)  # регистр назначения
        rs = parse_mem_operand(ops[1], where)  # регистр-адрес
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)  # кодируем инструкцию

    if mnem == "STORE":  # запись в память
        if len(ops) != 2:  # ожидаем Rd, [Rs]
            raise AsmError(f"{where}: STORE ожидает Rd, [Rs]")  # ошибка
        rd = parse_reg(ops[0], where)  # регистр с данными
        rs = parse_mem_operand(ops[1], where)  # регистр-адрес
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)  # кодируем инструкцию

    if mnem in BRANCHES:  # инструкции переходов
        if len(ops) != 1:  # ожидаем один адрес/метку
            raise AsmError(f"{where}: {mnem} ожидает абсолютный адрес/метку")  # ошибка
        target = ev.eval(ops[0], where)  # вычисляем абсолютный адрес
        if not (0 <= target <= 511):  # адрес должен попадать в ROM
            raise AsmError(f"{where}: адрес {target} вне ROM (0..511)")  # ошибка
        return encode(OPCODES[mnem], imm=target)  # кодируем переход с imm=target

    if mnem == "WAIT":  # ожидание заданного числа тактов
        if len(ops) != 1:  # ожидаем imm18
            raise AsmError(f"{where}: WAIT ожидает imm18")  # ошибка
        count = ev.eval(ops[0], where)  # вычисляем число тактов
        if not (0 <= count <= 262143):  # проверяем диапазон 18 бит
            raise AsmError(f"{where}: WAIT вне диапазона 18 бит: {count}")  # ошибка
        return encode(OPCODES[mnem], imm=count)  # кодируем инструкцию

    raise AsmError(f"{where}: неизвестная мнемоника '{mnem}'")  # неизвестная инструкция


class Assembler:
    def __init__(self):
        self.symbols = {}  # таблица символов: метка/константа -> значение
        self.items = []  # список элементов программы (инструкции и данные)
        self.text_addr = 0  # текущий адрес в секции .text
        self.data_addr = 0  # текущий адрес в секции .data
        self.section = "text"  # текущая секция по умолчанию

    def first_pass(self, lines):
        ev = Evaluator(self.symbols)  # вычислитель выражений для первого прохода
        for line_no, raw in enumerate(lines, 1):  # перебираем строки с нумерацией с 1
            line = strip_comment(raw)  # удаляем комментарий из строки
            if not line:  # пустая строка или строка только с комментарием
                continue  # пропускаем
            where = f"строка {line_no}"  # контекст для сообщений об ошибках

            # метки в начале строки (возможно несколько)
            while True:  # обрабатываем все метки в начале строки
                m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*:\s*(.*)$", line)  # ищем метку
                if not m:  # метки больше нет
                    break  # выходим из цикла
                name = m.group(1)  # имя метки
                if name in self.symbols:  # метка уже объявлена
                    raise AsmError(f"{where}: повторное объявление '{name}'")  # ошибка
                addr = self.text_addr if self.section == "text" else self.data_addr  # адрес метки
                self.symbols[name] = addr  # сохраняем метку в таблице символов
                line = m.group(2).strip()  # переходим к остатку строки после метки

            if not line:  # после меток инструкции/директивы нет
                continue  # строка обработана

            if line.startswith("."):  # строка начинается с директивы
                # директива
                parts = line.split(None, 1)  # делим на имя директивы и аргументы
                directive = parts[0].lower()  # имя директивы в нижнем регистре
                rest = parts[1].strip() if len(parts) > 1 else ""  # аргументы директивы

                if directive == ".text":  # переключение на секцию кода
                    if rest:  # аргументы не допускаются
                        raise AsmError(f"{where}: .text не принимает аргументов")  # ошибка
                    self.section = "text"  # выбираем секцию кода
                elif directive == ".data":  # переключение на секцию данных
                    if rest:  # аргументы не допускаются
                        raise AsmError(f"{where}: .data не принимает аргументов")  # ошибка
                    self.section = "data"  # выбираем секцию данных
                elif directive == ".org":  # установка текущего адреса
                    val = ev.eval(rest, where)  # вычисляем новый адрес
                    if self.section == "text":  # для секции кода
                        if not (0 <= val <= 511):  # проверяем границы ROM
                            raise AsmError(f"{where}: .org вне ROM: {val}")  # ошибка
                        self.text_addr = val  # устанавливаем адрес в .text
                    else:  # для секции данных
                        if not (0 <= val <= 0xEF):  # проверяем границы RAM
                            raise AsmError(f"{where}: .org вне RAM (0x00..0xEF): {val}")  # ошибка
                        self.data_addr = val  # устанавливаем адрес в .data
                elif directive == ".equ":  # объявление константы
                    m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*,\s*(.+)$", rest)  # формат NAME, value
                    if not m:  # неверный формат
                        raise AsmError(f"{where}: формат .equ NAME, value")  # ошибка
                    name, expr = m.group(1), m.group(2)  # имя и выражение значения
                    if name in self.symbols:  # повторное объявление
                        raise AsmError(f"{where}: повторное объявление '{name}'")  # ошибка
                    self.symbols[name] = ev.eval(expr, where)  # вычисляем и сохраняем константу
                elif directive == ".word":  # размещение 16-битных слов в данных
                    exprs = split_operands(rest)  # разбираем список выражений
                    if not exprs:  # нужно хотя бы одно значение
                        raise AsmError(f"{where}: .word требует аргументов")  # ошибка
                    if self.section != "data":  # .word разрешён только в .data
                        raise AsmError(f"{where}: .word допустим только в .data")  # ошибка
                    for expr in exprs:  # для каждого значения создаём элемент
                        item = Item("data", self.data_addr, "word", line, line_no, [expr])  # элемент данных
                        self.items.append(item)  # добавляем в список
                        self.data_addr += 1  # сдвигаем адрес данных
                elif directive == ".str":  # размещение строки в данных
                    if self.section != "data":  # .str разрешён только в .data
                        raise AsmError(f"{where}: .str допустим только в .data")  # ошибка
                    s = parse_string(rest, where)  # разбираем строковый литерал
                    for ch in s:  # каждый символ строки — отдельное слово
                        item = Item("data", self.data_addr, "str", line, line_no, [ord(ch)])  # элемент символа
                        self.items.append(item)  # добавляем в список
                        self.data_addr += 1  # сдвигаем адрес данных
                else:  # неизвестная директива
                    raise AsmError(f"{where}: неизвестная директива '{directive}'")  # ошибка
                continue  # переходим к следующей строке

            # инструкция
            parts = line.split(None, 1)  # делим на мнемонику и операнды
            mnem = parts[0]  # мнемоника инструкции
            ops = split_operands(parts[1]) if len(parts) > 1 else []  # список операндов
            if self.section != "text":  # инструкции должны быть в .text
                raise AsmError(f"{where}: инструкция вне .text")  # ошибка
            item = Item("text", self.text_addr, "instr", line, line_no, ops)  # элемент инструкции
            item.kind = "instr"  # явно задаём тип элемента
            item.mnem = mnem  # сохраняем мнемонику для второго прохода
            self.items.append(item)  # добавляем инструкцию в список
            self.text_addr += 1  # сдвигаем адрес кода

    def second_pass(self):
        ev = Evaluator(self.symbols)  # вычислитель выражений с полной таблицей символов
        for item in self.items:  # проходим все элементы программы
            where = f"строка {item.line_no}"  # контекст для ошибок
            if item.kind == "instr":  # кодируем инструкцию
                item.word = encode_instruction(item.mnem, item.operands, ev, where)  # получаем 32-битное слово
            elif item.kind == "word":  # кодируем слово данных
                val = ev.eval(item.operands[0], where)  # вычисляем значение
                if not (-32768 <= val <= 65535):  # проверяем 16-битный диапазон
                    raise AsmError(f"{where}: .word вне диапазона 16 бит: {val}")  # ошибка
                item.word = val & 0xFFFF  # сохраняем младшие 16 бит
            elif item.kind == "str":  # кодируем символ строки
                item.word = item.operands[0] & 0xFFFF  # берём код символа (16 бит)

    def write(self, rom_path, ram_path, listing_path):
        text_items = [it for it in self.items if it.section == "text"]  # элементы секции кода
        data_items = [it for it in self.items if it.section == "data"]  # элементы секции данных

        # ROM: последовательно от 0 до максимального адреса, пропуски — NOP.
        max_addr = max((it.addr for it in text_items), default=-1)  # максимальный адрес кода
        rom = [0] * (max_addr + 1)  # массив ROM, заполненный NOP (0)
        for it in text_items:  # раскладываем инструкции по адресам
            rom[it.addr] = it.word  # записываем слово по его адресу
        with open(rom_path, "w", encoding="utf-8") as f:  # открываем ROM-файл для записи
            for word in rom:  # перебираем слова ROM
                f.write(f"{word:08X}\n")  # пишем 32-битное слово в hex

        # RAM: с адресными директивами @addr, чтобы поддержать .org 0x80.
        with open(ram_path, "w", encoding="utf-8") as f:  # открываем RAM-файл для записи
            prev = None  # предыдущий записанный адрес
            for it in sorted(data_items, key=lambda x: x.addr):  # сортируем данные по адресу
                if prev is None or it.addr != prev + 1:  # нужна новая адресная директива
                    f.write(f"@{it.addr:02X}\n")  # пишем адрес в формате @XX
                f.write(f"{it.word:04X}\n")  # пишем 16-битное слово данных
                prev = it.addr  # запоминаем текущий адрес

        # Листинг
        with open(listing_path, "w", encoding="utf-8") as f:  # открываем файл листинга
            f.write("addr  hex       binary                            mnemonic\n")  # заголовок таблицы
            f.write("----  --------  --------------------------------  ------------------------------\n")  # разделитель
            for it in sorted(text_items, key=lambda x: x.addr):  # выводим инструкции по порядку адресов
                f.write(f"{it.addr:04X}  {it.word:08X}  {it.word:032b}  {it.text}\n")  # строка листинга
            if data_items:  # если есть данные
                f.write("\n.data\n")  # заголовок секции данных
                f.write("addr  hex   source\n")  # заголовок таблицы данных
                f.write("----  ----  ------------------------------\n")  # разделитель
                for it in sorted(data_items, key=lambda x: x.addr):  # выводим данные по адресам
                    f.write(f"{it.addr:04X}  {it.word:04X}  {it.text}\n")  # строка данных

        return len(rom)  # возвращаем число слов ROM


def main():
    ap = argparse.ArgumentParser(description="Ассемблер kurBC (Reaction Tester)")  # создаём парсер аргументов
    ap.add_argument("source", help="исходный файл .asm")  # позиционный аргумент — исходник
    ap.add_argument("-o", "--rom", help="выходной ROM-файл (по умолчанию <stem>.hex)")  # путь к ROM
    ap.add_argument("--ram", help="выходной RAM-файл (по умолчанию ram.hex)")  # путь к RAM
    ap.add_argument("--listing", help="выходной листинг (по умолчанию listing.txt)")  # путь к листингу
    args = ap.parse_args()  # разбираем переданные аргументы

    src = Path(args.source)  # путь к исходному файлу
    if not src.exists():  # файл не найден
        print(f"Ошибка: файл {src} не найден", file=sys.stderr)  # сообщаем об ошибке
        return 1  # завершаем с кодом ошибки

    rom_path = Path(args.rom) if args.rom else src.with_suffix(".hex")  # определяем путь ROM
    ram_path = Path(args.ram) if args.ram else src.parent / "ram.hex"  # определяем путь RAM
    listing_path = Path(args.listing) if args.listing else src.parent / "listing.txt"  # определяем путь листинга

    try:
        lines = src.read_text(encoding="utf-8").splitlines()  # читаем исходник по строкам
        asm = Assembler()  # создаём экземпляр ассемблера
        asm.first_pass(lines)  # первый проход: метки, директивы, адреса
        asm.second_pass()  # второй проход: кодирование инструкций и данных
        n = asm.write(rom_path, ram_path, listing_path)  # записываем ROM, RAM и листинг
    except AsmError as exc:  # ошибка ассемблирования
        print(f"Ошибка ассемблера: {exc}", file=sys.stderr)  # печатаем сообщение в stderr
        return 1  # возвращаем код ошибки

    print(f"OK: {src} -> {rom_path} ({n} слов), {ram_path}, {listing_path}")  # сообщаем об успехе
    return 0  # успешное завершение


if __name__ == "__main__":  # запуск скрипта как программы
    sys.exit(main())  # вызываем main и возвращаем его код выхода
