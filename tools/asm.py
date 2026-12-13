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

import argparse
import ast
import re
import sys
from pathlib import Path

OPCODES = {
    "NOP":   0,
    "LI":    1,
    "CMPI":  2,
    "ADD":   3,
    "SHL":   4,
    "SHR":   5,
    "CMP":   6,
    "SUB":   7,
    "AND":   8,
    "OR":    9,
    "XOR":   10,
    "NOT":   11,
    "LOAD":  12,
    "STORE": 13,
    "BZ":    14,
    "BNE":   15,
    "BLT":   16,
    "BGE":   17,
    "JUMP":  18,
    "WAIT":  19,
    "HALT":  20,
    "HIGH_RES_TICK": 21,
}

R_TYPE = {"ADD", "SHL", "SHR", "SUB", "AND", "OR", "XOR"}
BRANCHES = {"BZ", "BNE", "BLT", "BGE", "JUMP"}


class AsmError(Exception):
    pass


def strip_comment(line: str) -> str:
    """Удаляет комментарий, не трогая содержимое строковых литералов."""
    out = []
    in_str = False
    escaped = False
    i = 0
    while i < len(line):
        ch = line[i]
        if in_str:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
            continue
        if ch == ";":
            break
        if ch == "#":
            break
        if ch == "/" and i + 1 < len(line) and line[i + 1] == "/":
            break
        out.append(ch)
        i += 1
    return "".join(out).strip()


def split_operands(text: str):
    """Разделяет операнды по запятым вне строк и квадратных скобок."""
    if not text.strip():
        return []
    parts = []
    cur = []
    depth = 0
    in_str = False
    escaped = False
    for ch in text:
        if in_str:
            cur.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == '"':
                in_str = False
            continue
        if ch == '"':
            in_str = True
            cur.append(ch)
        elif ch == "[":
            depth += 1
            cur.append(ch)
        elif ch == "]":
            depth -= 1
            cur.append(ch)
        elif ch == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
        else:
            cur.append(ch)
    if cur:
        parts.append("".join(cur).strip())
    return parts


CHAR_RE = re.compile(r"'(\\.|[^'\\])'")


def replace_char_literals(expr: str) -> str:
    def repl(m):
        s = m.group(1)
        escapes = {"n": 10, "t": 9, "r": 13, "0": 0, "\\": 92, "'": 39, '"': 34}
        if s.startswith("\\"):
            return str(escapes.get(s[1], ord(s[1])))
        return str(ord(s))

    return CHAR_RE.sub(repl, expr)


class Evaluator:
    def __init__(self, symbols):
        self.symbols = symbols

    def eval(self, expr: str, where: str):
        expr = replace_char_literals(expr.strip())
        if not expr:
            raise AsmError(f"{where}: пустое выражение")
        try:
            tree = ast.parse(expr, mode="eval")
        except SyntaxError as exc:
            raise AsmError(f"{where}: синтаксическая ошибка в выражении '{expr}': {exc}")
        try:
            return self._node(tree.body, where)
        except KeyError as exc:
            raise AsmError(f"{where}: неизвестный символ {exc}")

    def _node(self, node, where):
        if isinstance(node, ast.Expression):
            return self._node(node.body, where)
        if isinstance(node, ast.Constant) and isinstance(node.value, int):
            return node.value
        if isinstance(node, ast.Name):
            if node.id not in self.symbols:
                raise AsmError(f"{where}: необъявленная метка/константа '{node.id}'")
            return self.symbols[node.id]
        if isinstance(node, ast.UnaryOp):
            val = self._node(node.operand, where)
            if isinstance(node.op, ast.USub):
                return -val
            if isinstance(node.op, ast.UAdd):
                return val
            if isinstance(node.op, ast.Invert):
                return ~val
            raise AsmError(f"{where}: неподдерживаемая унарная операция")
        if isinstance(node, ast.BinOp):
            a = self._node(node.left, where)
            b = self._node(node.right, where)
            if isinstance(node.op, ast.Add):
                return a + b
            if isinstance(node.op, ast.Sub):
                return a - b
            if isinstance(node.op, ast.Mult):
                return a * b
            if isinstance(node.op, ast.FloorDiv):
                return a // b
            if isinstance(node.op, ast.Mod):
                return a % b
            if isinstance(node.op, ast.LShift):
                return a << b
            if isinstance(node.op, ast.RShift):
                return a >> b
            if isinstance(node.op, ast.BitAnd):
                return a & b
            if isinstance(node.op, ast.BitOr):
                return a | b
            if isinstance(node.op, ast.BitXor):
                return a ^ b
            raise AsmError(f"{where}: неподдерживаемая бинарная операция")
        raise AsmError(f"{where}: неподдерживаемое выражение")


class Item:
    def __init__(self, section, addr, kind, text, line_no, operands=None):
        self.section = section
        self.addr = addr
        self.kind = kind
        self.text = text
        self.line_no = line_no
        self.operands = operands or []
        self.word = None


def parse_string(token: str, where: str) -> str:
    token = token.strip()
    if len(token) < 2 or token[0] != '"' or token[-1] != '"':
        raise AsmError(f"{where}: ожидается строковый литерал")
    body = token[1:-1]
    out = []
    i = 0
    escapes = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", "\\": "\\", '"': '"', "'": "'"}
    while i < len(body):
        ch = body[i]
        if ch == "\\":
            i += 1
            if i >= len(body):
                raise AsmError(f"{where}: незавершённая escape-последовательность")
            out.append(escapes.get(body[i], body[i]))
        else:
            out.append(ch)
        i += 1
    return "".join(out)


def parse_reg(token: str, where: str) -> int:
    m = re.fullmatch(r"[rR]([0-7])", token.strip())
    if not m:
        raise AsmError(f"{where}: ожидается регистр R0..R7, получено '{token}'")
    return int(m.group(1))


def parse_mem_operand(token: str, where: str) -> int:
    token = token.strip()
    m = re.fullmatch(r"\[\s*([rR][0-7])\s*\]", token)
    if m:
        return parse_reg(m.group(1), where)
    return parse_reg(token, where)


def encode(op, rd=0, rs=0, rt=0, imm=0) -> int:
    return ((op & 0x1F) << 27) | ((rd & 0x7) << 24) | \
           ((rs & 0x7) << 21) | ((rt & 0x7) << 18) | (imm & 0x3FFFF)


def encode_instruction(mnem, ops, ev, where):
    mnem = mnem.upper()

    if mnem == "HIGH_RES_TICK":
        if len(ops) != 1:
            raise AsmError(f"{where}: HIGH_RES_TICK Rd")
        return encode(21, rd=parse_reg(ops[0], where))

    if mnem == "NOP":
        if ops:
            raise AsmError(f"{where}: NOP не принимает операндов")
        return encode(OPCODES[mnem])

    if mnem == "HALT":
        if ops:
            raise AsmError(f"{where}: HALT не принимает операндов")
        return encode(OPCODES[mnem])

    if mnem == "LI":
        if len(ops) != 2:
            raise AsmError(f"{where}: LI ожидает Rd, imm18")
        rd = parse_reg(ops[0], where)
        imm = ev.eval(ops[1], where)
        if not (-131072 <= imm <= 262143):
            raise AsmError(f"{where}: LI imm вне диапазона 18 бит: {imm}")
        return encode(OPCODES[mnem], rd=rd, imm=imm)

    if mnem == "CMPI":
        if len(ops) != 2:
            raise AsmError(f"{where}: CMPI ожидает Rd, imm18")
        rd = parse_reg(ops[0], where)
        imm = ev.eval(ops[1], where)
        if not (-131072 <= imm <= 262143):
            raise AsmError(f"{where}: CMPI imm вне диапазона 18 бит: {imm}")
        return encode(OPCODES[mnem], rd=rd, imm=imm)

    if mnem in R_TYPE:
        if len(ops) != 3:
            raise AsmError(f"{where}: {mnem} ожидает Rd, Rs, Rt")
        rd = parse_reg(ops[0], where)
        rs = parse_reg(ops[1], where)
        rt = parse_reg(ops[2], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=rt)

    if mnem == "NOT":
        if len(ops) != 2:
            raise AsmError(f"{where}: NOT ожидает Rd, Rs")
        rd = parse_reg(ops[0], where)
        rs = parse_reg(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0)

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

    if mnem == "LOAD":
        if len(ops) != 2:
            raise AsmError(f"{where}: LOAD ожидает Rd, [Rs]")
        rd = parse_reg(ops[0], where)
        rs = parse_mem_operand(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)

    if mnem == "STORE":
        if len(ops) != 2:
            raise AsmError(f"{where}: STORE ожидает Rd, [Rs]")
        rd = parse_reg(ops[0], where)
        rs = parse_mem_operand(ops[1], where)
        return encode(OPCODES[mnem], rd=rd, rs=rs, rt=0, imm=0)

    if mnem in BRANCHES:
        if len(ops) != 1:
            raise AsmError(f"{where}: {mnem} ожидает абсолютный адрес/метку")
        target = ev.eval(ops[0], where)
        if not (0 <= target <= 511):
            raise AsmError(f"{where}: адрес {target} вне ROM (0..511)")
        return encode(OPCODES[mnem], imm=target)

    if mnem == "WAIT":
        if len(ops) != 1:
            raise AsmError(f"{where}: WAIT ожидает imm18")
        count = ev.eval(ops[0], where)
        if not (0 <= count <= 262143):
            raise AsmError(f"{where}: WAIT вне диапазона 18 бит: {count}")
        return encode(OPCODES[mnem], imm=count)

    raise AsmError(f"{where}: неизвестная мнемоника '{mnem}'")


class Assembler:
    def __init__(self):
        self.symbols = {}
        self.items = []
        self.text_addr = 0
        self.data_addr = 0
        self.section = "text"

    def first_pass(self, lines):
        ev = Evaluator(self.symbols)
        for line_no, raw in enumerate(lines, 1):
            line = strip_comment(raw)
            if not line:
                continue
            where = f"строка {line_no}"

            # метки в начале строки (возможно несколько)
            while True:
                m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*:\s*(.*)$", line)
                if not m:
                    break
                name = m.group(1)
                if name in self.symbols:
                    raise AsmError(f"{where}: повторное объявление '{name}'")
                addr = self.text_addr if self.section == "text" else self.data_addr
                self.symbols[name] = addr
                line = m.group(2).strip()

            if not line:
                continue

            if line.startswith("."):
                # директива
                parts = line.split(None, 1)
                directive = parts[0].lower()
                rest = parts[1].strip() if len(parts) > 1 else ""

                if directive == ".text":
                    if rest:
                        raise AsmError(f"{where}: .text не принимает аргументов")
                    self.section = "text"
                elif directive == ".data":
                    if rest:
                        raise AsmError(f"{where}: .data не принимает аргументов")
                    self.section = "data"
                elif directive == ".org":
                    val = ev.eval(rest, where)
                    if self.section == "text":
                        if not (0 <= val <= 511):
                            raise AsmError(f"{where}: .org вне ROM: {val}")
                        self.text_addr = val
                    else:
                        if not (0 <= val <= 0xEF):
                            raise AsmError(f"{where}: .org вне RAM (0x00..0xEF): {val}")
                        self.data_addr = val
                elif directive == ".equ":
                    m = re.match(r"^([A-Za-z_.][A-Za-z0-9_.]*)\s*,\s*(.+)$", rest)
                    if not m:
                        raise AsmError(f"{where}: формат .equ NAME, value")
                    name, expr = m.group(1), m.group(2)
                    if name in self.symbols:
                        raise AsmError(f"{where}: повторное объявление '{name}'")
                    self.symbols[name] = ev.eval(expr, where)
                elif directive == ".word":
                    exprs = split_operands(rest)
                    if not exprs:
                        raise AsmError(f"{where}: .word требует аргументов")
                    if self.section != "data":
                        raise AsmError(f"{where}: .word допустим только в .data")
                    for expr in exprs:
                        item = Item("data", self.data_addr, "word", line, line_no, [expr])
                        self.items.append(item)
                        self.data_addr += 1
                elif directive == ".str":
                    if self.section != "data":
                        raise AsmError(f"{where}: .str допустим только в .data")
                    s = parse_string(rest, where)
                    for ch in s:
                        item = Item("data", self.data_addr, "str", line, line_no, [ord(ch)])
                        self.items.append(item)
                        self.data_addr += 1
                else:
                    raise AsmError(f"{where}: неизвестная директива '{directive}'")
                continue

            # инструкция
            parts = line.split(None, 1)
            mnem = parts[0]
            ops = split_operands(parts[1]) if len(parts) > 1 else []
            if self.section != "text":
                raise AsmError(f"{where}: инструкция вне .text")
            item = Item("text", self.text_addr, "instr", line, line_no, ops)
            item.kind = "instr"
            item.mnem = mnem
            self.items.append(item)
            self.text_addr += 1

    def second_pass(self):
        ev = Evaluator(self.symbols)
        for item in self.items:
            where = f"строка {item.line_no}"
            if item.kind == "instr":
                item.word = encode_instruction(item.mnem, item.operands, ev, where)
            elif item.kind == "word":
                val = ev.eval(item.operands[0], where)
                if not (-32768 <= val <= 65535):
                    raise AsmError(f"{where}: .word вне диапазона 16 бит: {val}")
                item.word = val & 0xFFFF
            elif item.kind == "str":
                item.word = item.operands[0] & 0xFFFF

    def write(self, rom_path, ram_path, listing_path):
        text_items = [it for it in self.items if it.section == "text"]
        data_items = [it for it in self.items if it.section == "data"]

        # ROM: последовательно от 0 до максимального адреса, пропуски — NOP.
        max_addr = max((it.addr for it in text_items), default=-1)
        rom = [0] * (max_addr + 1)
        for it in text_items:
            rom[it.addr] = it.word
        with open(rom_path, "w", encoding="utf-8") as f:
            for word in rom:
                f.write(f"{word:08X}\n")

        # RAM: с адресными директивами @addr, чтобы поддержать .org 0x80.
        with open(ram_path, "w", encoding="utf-8") as f:
            prev = None
            for it in sorted(data_items, key=lambda x: x.addr):
                if prev is None or it.addr != prev + 1:
                    f.write(f"@{it.addr:02X}\n")
                f.write(f"{it.word:04X}\n")
                prev = it.addr

        # Листинг
        with open(listing_path, "w", encoding="utf-8") as f:
            f.write("addr  hex       binary                            mnemonic\n")
            f.write("----  --------  --------------------------------  ------------------------------\n")
            for it in sorted(text_items, key=lambda x: x.addr):
                f.write(f"{it.addr:04X}  {it.word:08X}  {it.word:032b}  {it.text}\n")
            if data_items:
                f.write("\n.data\n")
                f.write("addr  hex   source\n")
                f.write("----  ----  ------------------------------\n")
                for it in sorted(data_items, key=lambda x: x.addr):
                    f.write(f"{it.addr:04X}  {it.word:04X}  {it.text}\n")

        return len(rom)


def main():
    ap = argparse.ArgumentParser(description="Ассемблер kurBC (Reaction Tester)")
    ap.add_argument("source", help="исходный файл .asm")
    ap.add_argument("-o", "--rom", help="выходной ROM-файл (по умолчанию <stem>.hex)")
    ap.add_argument("--ram", help="выходной RAM-файл (по умолчанию ram.hex)")
    ap.add_argument("--listing", help="выходной листинг (по умолчанию listing.txt)")
    args = ap.parse_args()

    src = Path(args.source)
    if not src.exists():
        print(f"Ошибка: файл {src} не найден", file=sys.stderr)
        return 1

    rom_path = Path(args.rom) if args.rom else src.with_suffix(".hex")
    ram_path = Path(args.ram) if args.ram else src.parent / "ram.hex"
    listing_path = Path(args.listing) if args.listing else src.parent / "listing.txt"

    try:
        lines = src.read_text(encoding="utf-8").splitlines()
        asm = Assembler()
        asm.first_pass(lines)
        asm.second_pass()
        n = asm.write(rom_path, ram_path, listing_path)
    except AsmError as exc:
        print(f"Ошибка ассемблера: {exc}", file=sys.stderr)
        return 1

    print(f"OK: {src} -> {rom_path} ({n} слов), {ram_path}, {listing_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
