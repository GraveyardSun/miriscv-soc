# 008-soc T8 smoke firmware (RV32I, hand-assembled)
#
# Boots at 0x0 (boot_addr=0). Uses BRAM-flag words for TB handshake:
#   0x0000_0200  STATUS  1=started 2=uart 3=bram 4=timer 5=done (all pass)
#   0x0000_0204  ERROR   0=ok else failing-stage code
#   0x0000_020C  BRAM_PAT pattern written then read back (expect 0xA5A5_1234)
#   0x0000_0210  UART_CNT number of loopback bytes echoed (expect 4)
#   0x0000_0214  TIMER_VAL timer counter readback (expects > 0)
#   0x0000_0218..0x0000_0224  UART_BUF[0..3] echoed chars (expect "OK!\n")
#   0x0000_0228  DDR2_PAT readback of DDR2 word (expect 0x1234_5678)
#
# UART 16750 window base 0x6000_0000 (byte offsets, PADDR[2:0]):
#   +0 THR(w)/RBR(r)/DLL(DLAB) ; +1 IER/DLM(DLAB) ; +3 LCR ; +5 LSR
# LSR bits: DR=0, THRE=5, TEMT=6. Config 115200 8N1 @80MHz: DLL=0x2B DLM=0.
#
# ABI regs: a0-a3 params, t0-t6 scratch, s2/s3 status/error pointers.

    # ---------- entry / stack ----------
    li    sp,   0x20000
    li    s2,   0x200          # STATUS addr (byte)
    li    s3,   0x204          # ERROR  addr (byte)

    # STATUS = 1 (started)
    li    t0,   1
    sw    t0,   0(s2)

    # ---------- UART init: LCR DLAB=1 -> DLL/DLM -> LCR 8N1 ----------
    li    a0,   0x60000000
    li    t0,   0x80           # LCR DLAB
    sb    t0,   3(a0)
    li    t0,   0x2B           # DLL = 43
    sb    t0,   0(a0)
    li    t0,   0x00           # DLM = 0
    sb    t0,   1(a0)
    li    t0,   0x03           # LCR 8N1
    sb    t0,   3(a0)

    # ---- send "OK!\n" (4 bytes) with THRE polling ----
    li    a1,   0x4b4f         # 'O','K' -> "OK"
    li    a2,   0x0a21         # '!','\n'
    mv    a3,   a0

    # send 'O'=0x4F 'K'=0x4B '!'=0x21 '\n'=0x0A
    li    t0,   0x4F
    jal   ra,   uart_putc
    li    t0,   0x4B
    jal   ra,   uart_putc
    li    t0,   0x21
    jal   ra,   uart_putc
    li    t0,   0x0A
    jal   ra,   uart_putc

    # ---- receive 4 loopback bytes ----
    li    t5,   4              # counter
    li    s5,   0x218          # UART_BUF base
rx_loop:
    beq   t5,   x0,   rx_done
    jal   ra,   uart_getc      # t0 = received byte
    sb    t0,   0(s5)
    addi  t5,   t5,   -1
    addi  s5,   s5,   1
    j     rx_loop
rx_done:
    li    t0,   4
    li    s4,   0x210          # UART_CNT
    sw    t0,   0(s4)

    # STATUS = 2 (uart ok)
    li    t0,   2
    sw    t0,   0(s2)

    # ---------- BRAM RMW self-test ----------
    li    t0,   0xA5A51234
    li    t1,   0x20C          # BRAM_PAT
    sw    t0,   0(t1)
    lw    t2,   0(t1)
    bne   t0,   t2,   fail_bram

    # STATUS = 3
    li    t0,   3
    sw    t0,   0(s2)

    # ---------- Timer: enable & read counter ----------
    li    a0,   0x50000000
    li    t0,   1              # TIMER_CTRL: ENABLE=1, presc=0
    sw    t0,   4(a0)
    li    t3,   400000         # spin bound (prevents hang if timer broken)
    li    t4,   0
timer_wait:
    lw    t1,   0(a0)          # REG_TIMER
    bne   t1,   x0,   timer_ok
    addi  t4,   t4,   1
    blt   t4,   t3,   timer_wait
    j     fail_timer
timer_ok:
    li    s4,   0x214          # TIMER_VAL
    sw    t1,   0(s4)

    # STATUS = 4
    li    t0,   4
    sw    t0,   0(s2)

    # ---------- DDR2 (K2): TB шлёт токен по UART после калибровки,
    #                     firmware ждёт его, затем WR+RD 0x1234_5678 ----------
    jal   ra,   uart_getc      # токен-разрешение от TB (значение игнорируется)
    li    a0,   0x80000800
    li    t0,   0x12345678
    sw    t0,   0(a0)
    lw    t2,   0(a0)
    bne   t0,   t2,   fail_ddr
    li    s4,   0x228          # DDR2_PAT
    sw    t2,   0(s4)

    # STATUS = 5 (all pass) + завершающий маркер 'Z' по UART
    li    t0,   5
    sw    t0,   0(s2)
    li    t0,   0x5A           # 'Z' — все шаги прошли
    jal   ra,   uart_putc

hlt:
    j     hlt

    # ---------- failure helpers: set ERROR and STATUS=0xFF ----------
fail_bram:
    li    t0,   1
    j     fail_common
fail_timer:
    li    t0,   2
    j     fail_common
fail_ddr:
    li    t0,   3
    j     fail_common
fail_common:
    sw    t0,   0(s3)          # ERROR
    li    t0,   0xFF           # STATUS
    sw    t0,   0(s2)
    li    t0,   0x46           # 'F' — провал
    jal   ra,   uart_putc
    j     hlt

    # ---------- subroutine: uart_putc (t0 = byte, a0 = base) ----------
    # poll LSR.THRE (bit5) then write THR
uart_putc:
    li    t1,   0x20           # THRE mask
pu_wait:
    lbu   t2,   5(a0)
    and   t2,   t2,   t1
    beq   t2,   x0,   pu_wait
    sb    t0,   0(a0)
    ret

    # ---------- subroutine: uart_getc (returns byte in t0) ----------
    # poll LSR.DR (bit0) then read RBR
uart_getc:
    li    t1,   1              # DR mask
pg_wait:
    lbu   t2,   5(a0)
    and   t2,   t2,   t1
    beq   t2,   x0,   pg_wait
    lbu   t0,   0(a0)
    ret

# ---------------------------------------------------------------
# Test-slot layout reminder (matches TB):
#   STATUS 0x200 ERR 0x204 PAT 0x20C CNT 0x210
#   TIMER 0x214 UART_BUF 0x218..0x224 DDR2_PAT 0x228
# ---------------------------------------------------------------