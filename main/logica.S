/* =============================================================================
 * logica.S — Procesamiento de las lecturas y decision de riego (RISC-V asm)
 *
 *   int promedio_muestras(int canal)
 *   int evaluar_umbral(int valor, int umbral_on, int umbral_off, int estado_prev)
 *   int decidir_estado(int suelo_seco, int hay_agua)
 * ============================================================================= */
#include "riego.h"

.equ N_MUESTRAS,     8
.equ LOG2_MUESTRAS,  3              /* 8 = 2^3 -> dividir es desplazar 3 bits */

.section .text
.global promedio_muestras
.global evaluar_umbral
.global decidir_estado
.extern adc_leer

/* -----------------------------------------------------------------------------
 * promedio_muestras(canal)  a0 = canal ADC
 * Toma 8 lecturas y devuelve el promedio en a0 (-1 si alguna lectura fallo).
 * La division por 8 se hace con srli (1 ciclo) en lugar de div (hasta 12+).
 * Pila: ra, s0 = canal, s1 = suma, s2 = contador
 * --------------------------------------------------------------------------- */
.align 2
promedio_muestras:
    addi sp, sp, -16
    sw   ra, 12(sp)
    sw   s0, 8(sp)
    sw   s1, 4(sp)
    sw   s2, 0(sp)

    mv   s0, a0                     /* s0 = canal                     */
    li   s1, 0                      /* s1 = suma                      */
    li   s2, N_MUESTRAS             /* s2 = muestras restantes        */
prom_loop:
    mv   a0, s0
    call adc_leer                   /* a0 = lectura o -1              */
    bltz a0, prom_fin               /* error -> devolver -1           */
    add  s1, s1, a0                 /* suma += lectura                */
    addi s2, s2, -1
    bnez s2, prom_loop

    srli a0, s1, LOG2_MUESTRAS      /* promedio = suma / 8            */
prom_fin:
    lw   s2, 0(sp)
    lw   s1, 4(sp)
    lw   s0, 8(sp)
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret

/* -----------------------------------------------------------------------------
 * evaluar_umbral(valor, umbral_on, umbral_off, estado_prev)
 *   a0 = valor  a1 = umbral_on  a2 = umbral_off  a3 = estado previo (0/1)
 * Comparador con histeresis (umbral_off < umbral_on):
 *   valor > umbral_on   -> 1
 *   valor < umbral_off  -> 0
 *   en la zona intermedia se mantiene el estado previo
 * Asi una lectura que oscila cerca del limite no genera transiciones falsas.
 * Funcion hoja: no usa la pila.
 * --------------------------------------------------------------------------- */
.align 2
evaluar_umbral:
    blt  a1, a0, umbral_activo      /* umbral_on < valor -> 1         */
    blt  a0, a2, umbral_inactivo    /* valor < umbral_off -> 0        */
    mv   a0, a3                     /* zona de histeresis             */
    ret
umbral_activo:
    li   a0, 1
    ret
umbral_inactivo:
    li   a0, 0
    ret

/* -----------------------------------------------------------------------------
 * decidir_estado(suelo_seco, hay_agua)   a0 = suelo seco (0/1)  a1 = agua (0/1)
 * Combina los dos sensores en una sola decision:
 *   suelo humedo              -> REPOSO   (sin importar el agua)
 *   suelo seco  y con agua    -> REGANDO
 *   suelo seco  y sin agua    -> ALERTA
 * --------------------------------------------------------------------------- */
.align 2
decidir_estado:
    beqz a0, estado_reposo          /* humedad adecuada               */
    bnez a1, estado_regando         /* seco y hay agua                */
    li   a0, ESTADO_ALERTA          /* seco y sin agua                */
    ret
estado_regando:
    li   a0, ESTADO_REGANDO
    ret
estado_reposo:
    li   a0, ESTADO_REPOSO
    ret
