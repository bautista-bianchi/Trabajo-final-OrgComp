/* =============================================================================
 * uart.S — Comunicacion serie con la PC (RISC-V Assembly)
 * Misma interfaz que la practica 11:  uart_send / uart_receive / uart_puts
 *
 * La placa SuperMini no tiene conversor USB-serie: el cable USB va al
 * periferico interno USB-Serial/JTAG, que la PC ve como /dev/ttyACM0.
 * Escribir en los registros de UART0 (0x60000000) en esa placa saca los datos
 * por GPIO21/GPIO20, no por el cable. Por eso hay dos implementaciones:
 *
 *   USAR_UART0 = 0 (por defecto)  -> USB-Serial/JTAG, base 0x60043000
 *       0x00 EP1_REG       byte a enviar / byte recibido (bits 7:0)
 *       0x04 EP1_CONF_REG  bit0 WR_DONE                (escribir 1 = enviar paquete)
 *                          bit1 SERIAL_IN_EP_DATA_FREE (1 = se puede escribir)
 *                          bit2 SERIAL_OUT_EP_DATA_AVAIL (1 = hay dato recibido)
 *
 *   USAR_UART0 = 1  -> UART0 por registros, como en clase (para usar con un
 *                      adaptador USB-UART en GPIO21 TX / GPIO20 RX)
 *       0x00 UART_FIFO_REG
 *       0x1C UART_STATUS_REG  bits 25:16 TXFIFO_CNT, bits 9:0 RXFIFO_CNT
 *       (segun el Technical Reference Manual; la FIFO TX tiene 128 bytes)
 * ============================================================================= */
#ifndef USAR_UART0
#define USAR_UART0 0
#endif

.section .text
.global uart_send
.global uart_receive
.global uart_puts

.equ TIMEOUT_TX, 20000              /* iteraciones maximas esperando lugar */

#if USAR_UART0
/* ============================ UART0 =========================================== */
.equ UART0_BASE,        0x60000000
.equ UART_FIFO_REG,     (UART0_BASE + 0x00)
.equ UART_STATUS_REG,   (UART0_BASE + 0x1C)
.equ TXFIFO_LIMITE,     126         /* esperar si hay 126 o mas bytes en la FIFO */

/* uart_putc_raw: a0 = caracter. No usa la pila (funcion hoja). */
.align 2
uart_putc_raw:
    li   t3, TIMEOUT_TX
    li   t0, UART_STATUS_REG
1:  lw   t1, 0(t0)                  /* leer estado                    */
    srli t1, t1, 16
    andi t1, t1, 0x3FF              /* t1 = TXFIFO_CNT                */
    li   t2, TXFIFO_LIMITE
    bltu t1, t2, 2f                 /* hay lugar -> escribir          */
    addi t3, t3, -1
    bnez t3, 1b                     /* seguir esperando               */
    ret                             /* timeout: se descarta el byte   */
2:  li   t0, UART_FIFO_REG
    sw   a0, 0(t0)                  /* enviar caracter (sw, no sb)    */
    ret

uart_flush:                         /* UART0 transmite sola           */
    ret

.align 2
uart_receive:
    li   t0, UART_STATUS_REG
    lw   t1, 0(t0)
    andi t1, t1, 0x3FF              /* RXFIFO_CNT                     */
    beqz t1, uart_no_data           /* FIFO vacia -> 0                */
    li   t0, UART_FIFO_REG
    lw   a0, 0(t0)
    andi a0, a0, 0xFF               /* quedarse con 8 bits            */
    ret

#else
/* ========================= USB-Serial/JTAG ===================================== */
.equ USJ_BASE,          0x60043000
.equ USJ_EP1_REG,       (USJ_BASE + 0x00)
.equ USJ_EP1_CONF_REG,  (USJ_BASE + 0x04)
.equ USJ_WR_DONE,       (1 << 0)
.equ USJ_IN_DATA_FREE,  (1 << 1)
.equ USJ_OUT_DATA_AVAIL,(1 << 2)

/* uart_putc_raw: a0 = caracter. Si la FIFO de 64 bytes esta llena, fuerza
 * el envio del paquete (WR_DONE) y espera con timeout: si la PC no esta
 * leyendo, el byte se descarta y el programa sigue funcionando. */
.align 2
uart_putc_raw:
    li   t3, TIMEOUT_TX
    li   t0, USJ_EP1_CONF_REG
    lw   t1, 0(t0)
    andi t1, t1, USJ_IN_DATA_FREE
    bnez t1, 2f                     /* hay lugar -> escribir          */
    li   t2, USJ_WR_DONE
    sw   t2, 0(t0)                  /* FIFO llena: enviar al host     */
1:  lw   t1, 0(t0)
    andi t1, t1, USJ_IN_DATA_FREE
    bnez t1, 2f                     /* ya hay lugar                   */
    addi t3, t3, -1
    bnez t3, 1b
    ret                             /* timeout: se descarta el byte   */
2:  li   t0, USJ_EP1_REG
    sw   a0, 0(t0)                  /* cargar el byte en la FIFO      */
    ret

/* uart_flush: indica que el paquete esta completo y se puede enviar */
.align 2
uart_flush:
    li   t0, USJ_EP1_CONF_REG
    li   t1, USJ_WR_DONE
    sw   t1, 0(t0)
    ret

.align 2
uart_receive:
    li   t0, USJ_EP1_CONF_REG
    lw   t1, 0(t0)
    andi t1, t1, USJ_OUT_DATA_AVAIL
    beqz t1, uart_no_data           /* nada recibido -> 0             */
    li   t0, USJ_EP1_REG
    lw   a0, 0(t0)
    andi a0, a0, 0xFF
    ret
#endif

/* ============================ Comunes ========================================= */
uart_no_data:
    li   a0, 0                      /* retornar 0 = sin dato          */
    ret

/* -----------------------------------------------------------------------------
 * uart_send(c)  a0 = caracter a enviar
 * --------------------------------------------------------------------------- */
.align 2
uart_send:
    addi sp, sp, -16
    sw   ra, 12(sp)
    call uart_putc_raw
    call uart_flush
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

/* -----------------------------------------------------------------------------
 * uart_puts(str)  a0 = direccion del string terminado en NULL
 * Retorna a0 = cantidad de caracteres enviados.
 * Pila: ra, s0 (puntero), s1 (contador)   — frame alineado a 16 (ABI)
 * --------------------------------------------------------------------------- */
.align 2
uart_puts:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)

    mv   s0, a0                     /* s0 = puntero al string         */
    li   s1, 0                      /* s1 = contador                  */
puts_loop:
    lbu  a0, 0(s0)                  /* leer caracter                  */
    beqz a0, puts_end               /* NULL -> fin                    */
    call uart_putc_raw
    addi s0, s0, 1                  /* siguiente caracter             */
    addi s1, s1, 1                  /* contar                         */
    j    puts_loop
puts_end:
    call uart_flush                 /* enviar lo que quede            */
    mv   a0, s1
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret
