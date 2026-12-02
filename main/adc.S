/* =============================================================================
 * adc.S — Lectura del ADC1 en RISC-V assembly (basado en ADC.S de la practica)
 *
 * El handle del ADC lo crea C (la configuracion del ADC con calibracion,
 * atenuacion y arbitraje del periferico es demasiado compleja para asm).
 * Este modulo guarda el handle y hace las lecturas de cualquier canal.
 *
 *   void adc_guardar_handle(adc_oneshot_unit_handle_t h)
 *   int  adc_leer(int canal)      -> 0..4095, o -1 si hubo error
 * ============================================================================= */
.extern adc_oneshot_read            /* esp_err_t adc_oneshot_read(h, canal, int *out) */

.section .data
.align 2
_adc_handle: .word 0

.section .text
.global adc_guardar_handle
.global adc_leer

/* a0 = handle */
.align 2
adc_guardar_handle:
    la   t0, _adc_handle
    sw   a0, 0(t0)
    ret

/* -----------------------------------------------------------------------------
 * adc_leer(canal)   a0 = canal
 * Marco de pila (16 bytes):  12(sp) = ra    0(sp) = resultado de la lectura
 * --------------------------------------------------------------------------- */
.align 2
adc_leer:
    addi sp, sp, -16
    sw   ra, 12(sp)

    mv   a1, a0                     /* a1 = canal                     */
    la   t0, _adc_handle
    lw   a0, 0(t0)                  /* a0 = handle                    */
    mv   a2, sp                     /* a2 = &resultado (en la pila)   */
    call adc_oneshot_read           /* a0 = esp_err_t (0 = ESP_OK)    */

    bnez a0, adc_leer_error
    lw   a0, 0(sp)                  /* a0 = valor crudo               */
    j    adc_leer_fin
adc_leer_error:
    li   a0, -1
adc_leer_fin:
    lw   ra, 12(sp)
    addi sp, sp, 16
    ret
