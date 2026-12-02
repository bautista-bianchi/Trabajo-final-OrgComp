/* =============================================================================
 * gpio.S — Driver GPIO para ESP32-C3 (RISC-V Assembly)
 * Basado en Drivers_outs.S de la practica.
 *
 * Registros del periferico GPIO (base 0x60004000):
 *   0x0008  GPIO_OUT_W1TS_REG  Write-1-To-Set   (pone en HIGH los bits = 1)
 *   0x000C  GPIO_OUT_W1TC_REG  Write-1-To-Clear (pone en LOW  los bits = 1)
 *   0x0020  GPIO_ENABLE_REG    Habilita pines como salida (bit N = GPIO N)
 *
 * El pad se pasa a funcion GPIO desde C (gpio_reset_pin), porque en el C3
 * el GPIO4 arranca como MTMS (JTAG) y eso se configura en IO_MUX.
 * ============================================================================= */
.section .text
.global configurar_gpio_asm
.global salida_alto_asm
.global salida_bajo_asm

.equ GPIO_BASE_ADDR,    0x60004000
.equ GPIO_OUT_W1TS_REG, 0x0008
.equ GPIO_OUT_W1TC_REG, 0x000C
.equ GPIO_ENABLE_REG,   0x0020

/* -----------------------------------------------------------------------------
 * configurar_gpio_asm(pin)   a0 = numero de pin
 * Habilita el pin como salida con lectura-modificacion-escritura,
 * para no afectar a los pines ya habilitados.
 * --------------------------------------------------------------------------- */
.align 2
configurar_gpio_asm:
    li   t0, GPIO_BASE_ADDR
    addi t0, t0, GPIO_ENABLE_REG        /* t0 = 0x60004020          */
    li   t1, 1
    sll  t1, t1, a0                     /* t1 = 1 << pin            */
    lw   t2, 0(t0)                      /* leer ENABLE actual       */
    or   t2, t2, t1                     /* activar solo este bit    */
    sw   t2, 0(t0)                      /* escribir                 */
    ret

/* -----------------------------------------------------------------------------
 * salida_alto_asm(pin)   a0 = numero de pin  -> pin en HIGH (atomico)
 * --------------------------------------------------------------------------- */
.align 2
salida_alto_asm:
    li   t0, GPIO_BASE_ADDR
    addi t0, t0, GPIO_OUT_W1TS_REG      /* t0 = 0x60004008          */
    li   t1, 1
    sll  t1, t1, a0
    sw   t1, 0(t0)
    ret

/* -----------------------------------------------------------------------------
 * salida_bajo_asm(pin)   a0 = numero de pin  -> pin en LOW (atomico)
 * --------------------------------------------------------------------------- */
.align 2
salida_bajo_asm:
    li   t0, GPIO_BASE_ADDR
    addi t0, t0, GPIO_OUT_W1TC_REG      /* t0 = 0x6000400C          */
    li   t1, 1
    sll  t1, t1, a0
    sw   t1, 0(t0)
    ret
