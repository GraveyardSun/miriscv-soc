#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Mini RV32I assembler for the 008-soc smoke firmware (no RISC-V toolchain on host).

Reads tb/fw/prog.s, resolves labels, encodes 32-bit RV32I instructions and
writes tb/fw/prog.mem as one 8-digit hex word per line ($readmemh format,
DRAM word-index addressing: line 0 -> BRAM word 0 / byte addr 0x0).

Supported: nop li lui auipc addi add sub sll slt sltu xor or and slli srli
srai sw sh sb lw lh lhu lb lbu beq bne blt bge bltu bgeu jal jalr ret mv j.
Comments start with '#' (whole line or trailing). Statement is:
    [label:]  op  rd, rs1, rs2|imm   or   op rd, imm(rs1)   or   op rd,label
Immediates: decimal or 0x hex (both sign-extended as needed).
"""

import re, sys, os

# ---- register aliases (RV32 ABI) ----
REG = {
    'zero': 0, 'ra': 1, 'sp': 2, 'gp': 3, 'tp': 4,
    't0': 5, 't1': 6, 't2': 7,
    's0': 8, 'fp': 8, 's1': 9,
    'a0': 10, 'a1': 11, 'a2': 12, 'a3': 13, 'a4': 14, 'a5': 15,
    'a6': 16, 'a7': 17,
    's2': 18, 's3': 19, 's4': 20, 's5': 21, 's6': 22, 's7': 23,
    's8': 24, 's9': 25, 's10': 26, 's11': 27,
    't3': 28, 't4': 29, 't5': 30, 't6': 31,
}
for _i in range(32):
    REG['x%d' % _i] = _i

def reg(s):
    s = s.strip()
    if s in REG:
        return REG[s]
    raise ValueError('unknown register: %r' % s)

# ---- opcodes / funct3 ----
OP, OPIMM, LUI, AUIPC = 0x33, 0x13, 0x37, 0x17
JAL, JALR, LOAD, STORE = 0x6F, 0x67, 0x03, 0x23
BRANCH = 0x63

def sgn(x, bits):
    x &= (1 << bits) - 1
    if x & (1 << (bits - 1)):
        x -= (1 << bits)
    return x

def R(f7, rs2, rs1, f3, rd, op):
    return ((f7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def I(imm, rs1, f3, rd, op):
    return ((sgn(imm, 12) & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def S(imm, rs2, rs1, f3, op):
    v = sgn(imm, 12) & 0xFFF
    return (((v >> 5) & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | ((v & 0x1F) << 7) | (op & 0x7F)

def B(imm, rs2, rs1, f3, op):
    v = sgn(imm, 13) & 0x1FFF
    return (((v >> 12) & 1) << 31) | (((v >> 5) & 0x3F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((f3 & 7) << 12) | (((v >> 1) & 0xF) << 8) | (((v >> 11) & 1) << 7) | (op & 0x7F)

def U(imm, rd, op):
    return ((sgn(imm, 20) & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def J(imm, rd, op):
    v = sgn(imm, 21) & 0x1FFFFF
    return (((v >> 20) & 1) << 31) | (((v >> 1) & 0x3FF) << 21) | (((v >> 11) & 1) << 20) | (((v >> 12) & 0xFF) << 12) | ((rd & 0x1F) << 7) | (op & 0x7F)

def imm(s):
    s = s.strip()
    return int(s, 0)  # handles 0x / 0b / decimal / negative

def parse_imm_rs1(operand):
    # "(imm)" after rs1; fallback to bare register with offset 0
    m = re.match(r'^(.*)\((.*)\)$', operand.strip())
    if m:
        return reg(m.group(2)), imm(m.group(1))
    return reg(operand), 0

# ---- helpers ----
def imm_within(v):
    return -2048 <= v <= 2047

def main():
    base = os.path.dirname(os.path.abspath(__file__))
    src = os.path.join(base, 'prog.s')
    out = os.path.join(base, 'prog.mem')

    with open(src, 'r', encoding='utf-8') as f:
        raw = f.readlines()

    stmts = []
    for ln in raw:
        code = ln.split('#', 1)[0].strip()
        if not code:
            continue
        label = None
        mm = re.match(r'^([.\w\d]+):\s*(.*)$', code)
        if mm:
            label = mm.group(1)
            code = mm.group(2).strip()
        toks = re.split(r'[\s,]+', code) if code else []
        toks = [t for t in toks if t]
        stmts.append((label, toks))

    # ---- size pass: label -> byte addr ----
    labels = {}
    addr = 0
    def size_of(toks):
        if not toks:
            return 0
        if toks[0] == 'li':
            val = imm(toks[2])
            if imm_within(val) or (val & 0xFFF) == 0:
                return 4
            return 8
        return 4
    for (lbl, toks) in stmts:
        if lbl:
            labels[lbl] = addr
        addr += size_of(toks)

    # ---- emit pass ----
    words = []
    pc = 0
    def emit(word):
        nonlocal pc
        words.append(word & 0xFFFFFFFF)
        pc += 4

    for (lbl, toks) in stmts:
        if not toks:
            continue
        op = toks[0]
        operands = toks[1:]

        def need(n):
            if len(operands) != n:
                raise ValueError('%s at 0x%x expects %d operands, got %d' % (op, pc, n, len(operands)))

        if op == 'nop':
            emit(I(0, 0, 0, 0, OPIMM))
        elif op == 'mv':
            need(2); emit(I(0, reg(operands[1]), 0, reg(operands[0]), OPIMM))
        elif op == 'li':
            val = imm(operands[1]); rd = reg(operands[0])
            if imm_within(val):
                emit(I(val, 0, 0, rd, OPIMM))
            elif (val & 0xFFF) == 0:
                # word-aligned positive -> single LUI
                emit(U((val >> 12) & 0xFFFFF, rd, LUI))
            else:
                upper = (val + 0x800) >> 12 & 0xFFFFF
                emit(U(upper, rd, LUI))
                lower = val - (upper << 12)
                if not (-2048 <= lower <= 2047):
                    raise ValueError('li %d: unhandled lower %d' % (val, lower))
                emit(I(lower, rd, 0, rd, OPIMM))
        elif op == 'lui':
            need(2); emit(U(imm(operands[1]), reg(operands[0]), LUI))
        elif op == 'auipc':
            need(2); emit(U(imm(operands[1]), reg(operands[0]), AUIPC))
        elif op == 'addi':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 0, reg(operands[0]), OPIMM))
        elif op == 'slli':
            need(3); emit(I(imm(operands[2]) & 0x3F, reg(operands[1]), 1, reg(operands[0]), OPIMM))
        elif op == 'srli':
            need(3); emit(R(0, imm(operands[2]) & 0x1F, reg(operands[1]), 5, reg(operands[0]), OPIMM))
        elif op == 'srai':
            need(3); emit(R(0x20, imm(operands[2]) & 0x1F, reg(operands[1]), 5, reg(operands[0]), OPIMM))
        elif op == 'slti':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 2, reg(operands[0]), OPIMM))
        elif op == 'sltiu':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 3, reg(operands[0]), OPIMM))
        elif op == 'xori':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 4, reg(operands[0]), OPIMM))
        elif op == 'ori':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 6, reg(operands[0]), OPIMM))
        elif op == 'andi':
            need(3); emit(I(imm(operands[2]), reg(operands[1]), 7, reg(operands[0]), OPIMM))
        elif op in ('add', 'sub', 'sll', 'slt', 'sltu', 'xor', 'or', 'and', 'srl', 'sra'):
            need(3)
            f3 = {'add':0,'sub':0,'sll':1,'slt':2,'sltu':3,'xor':4,'or':6,'and':7,'srl':5,'sra':5}[op]
            f7 = 0
            if op in ('sub', 'sra'):
                f7 = 0x20
            emit(R(f7, reg(operands[2]), reg(operands[1]), f3, reg(operands[0]), OP))
        elif op in ('lw', 'lh', 'lhu', 'lb', 'lbu'):
            need(2)
            f3 = {'lb':0,'lh':1,'lw':2,'lbu':4,'lhu':5}[op]
            rs1, off = parse_imm_rs1(operands[1]) if '(' in operands[1] else (reg(operands[1]), 0)
            emit(I(off, rs1, f3, reg(operands[0]), LOAD))
        elif op in ('sw', 'sh', 'sb'):
            need(2)
            f3 = {'sb':0,'sh':1,'sw':2}[op]
            rs1, off = parse_imm_rs1(operands[1])
            emit(S(off, reg(operands[0]), rs1, f3, STORE))
        elif op in ('beq', 'bne', 'blt', 'bge', 'bltu', 'bgeu'):
            need(3)
            f3 = {'beq':0,'bne':1,'blt':4,'bge':5,'bltu':6,'bgeu':7}[op]
            target = labels[operands[2]]
            emit(B(target - pc, reg(operands[1]), reg(operands[0]), f3, BRANCH))
        elif op == 'jal':
            need(2)
            target = labels[operands[1]]
            emit(J(target - pc, reg(operands[0]), JAL))
        elif op == 'j':
            need(1)
            target = labels[operands[0]]
            emit(J(target - pc, 0, JAL))
        elif op == 'jalr':
            # jalr rd, rs1, imm  (standard)  OR  jalr rd, imm(rs1)
            if len(operands) == 2 and '(' in operands[1]:
                rs1, off = parse_imm_rs1(operands[1])
                emit(I(off, rs1, 0, reg(operands[0]), JALR))
            elif len(operands) == 3:
                emit(I(imm(operands[2]), reg(operands[1]), 0, reg(operands[0]), JALR))
            else:
                raise ValueError('bad jalr at 0x%x' % pc)
        elif op == 'ret':
            emit(I(0, 1, 0, 0, JALR))
        else:
            raise ValueError('unknown op %r at 0x%x' % (op, pc))

    with open(out, 'w', encoding='utf-8') as f:
        for w in words:
            f.write('%08x\n' % w)
    print('ASM OK: %d words (%d bytes) -> %s' % (len(words), len(words) * 4, out))

if __name__ == '__main__':
    main()