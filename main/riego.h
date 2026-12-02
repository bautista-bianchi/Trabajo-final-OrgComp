/* =============================================================================
 * riego.h — Interfaz entre C y los modulos en assembler RISC-V
 *
 * Se incluye desde main.c y desde logica.S (los .S pasan por el preprocesador).
 * La parte de prototipos solo la ve el compilador de C.
 *
 * Convencion de llamada ilp32: argumentos en a0..a7, retorno en a0.
 * ============================================================================= */
#ifndef RIEGO_H
#define RIEGO_H

/* ---- Pines (ver circuito.png) ---- */
#define PIN_LED_RIEGO      4    /* GPIO4 -> 220 ohm -> LED -> GND        */
#define CANAL_SUELO        0    /* ADC1_CH0 = GPIO0 <- AO del YL-38       */
#define CANAL_AGUA         1    /* ADC1_CH1 = GPIO1 <- S del water sensor */

/* ---- Estados del sistema (los devuelve decidir_estado en logica.S) ---- */
#define ESTADO_REPOSO      0    /* humedad adecuada                        */
#define ESTADO_REGANDO     1    /* suelo seco y hay agua                   */
#define ESTADO_ALERTA      2    /* suelo seco pero NO hay agua             */

#ifndef __ASSEMBLER__
#include <stdint.h>

/* gpio.S — acceso directo a registros GPIO (base 0x60004000) */
void configurar_gpio_asm(int pin);
void salida_alto_asm(int pin);
void salida_bajo_asm(int pin);

/* uart.S — puerto serie hacia la PC (USB-Serial/JTAG o UART0) */
void uart_send(char c);
int  uart_puts(const char *s);      /* devuelve cantidad de caracteres enviados */
char uart_receive(void);            /* 0 si no hay dato                         */

/* adc.S — lectura del ADC usando el handle creado en C */
void adc_guardar_handle(void *handle);
int  adc_leer(int canal);           /* 0..4095, o -1 si hubo error              */

/* logica.S — procesamiento y decision */
int  promedio_muestras(int canal);  /* promedio de 8 lecturas, -1 si error      */
int  evaluar_umbral(int valor, int umbral_on, int umbral_off, int estado_prev);
int  decidir_estado(int suelo_seco, int hay_agua);
#endif

#endif /* RIEGO_H */
