/* =============================================================================
 * main.c — Proyecto 17: Sistema de riego automatico (ESP32-C3)
 *
 * C se encarga de:  inicializar el ADC (driver ESP-IDF), preparar el pad del
 *                   LED, la temporizacion (FreeRTOS), la maquina de estados,
 *                   el armado de los mensajes y el reporte periodico.
 * ASM se encarga de: GPIO por registros, puerto serie por registros, lectura
 *                   del ADC, promedio, histeresis y decision (ver riego.h).
 *
 * Cada 3 s se informan por terminal los niveles de humedad y de agua; cada
 * transicion de estado se avisa ademas con una linea [TRANSICION].
 * ============================================================================= */
#include <stdio.h>
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "driver/gpio.h"
#include "esp_adc/adc_oneshot.h"
#include "riego.h"

/* ---- Umbrales (calibrar con los raw de las lineas [LECTURA]) ----
 * YL-38: cuanto mas seca la tierra, MAYOR el valor (0..4095).
 * Water sensor: cuanto mas sumergido, MAYOR el valor.
 * Cada sensor usa dos umbrales (histeresis) para no oscilar en el limite. */
#define SUELO_SECO_SOBRE      2800   /* > 2800 -> suelo SECO              */
#define SUELO_HUMEDO_BAJO     2400   /* < 2400 -> suelo HUMEDO            */
#define AGUA_HAY_SOBRE        1000   /* > 1000 -> CON agua                */
#define AGUA_NO_HAY_BAJO       600   /* <  600 -> SIN agua                */

/* ---- Temporizacion ---- */
#define TICK_MS                100   /* periodo del bucle principal        */
#define TICKS_MUESTREO          30   /* muestrear e informar cada 3 s      */
#define ADC_MAX               4095   /* fondo de escala del ADC (12 bits)  */
#define TICKS_PARPADEO           5   /* LED de alerta: cambia cada 0,5 s   */
#define TICKS_RECORDATORIO     100   /* repetir aviso de alerta cada 10 s  */

static const char *const DESC_ESTADO[] = {
    [ESTADO_REPOSO]  = "HUMEDAD ADECUADA, EN REPOSO",
    [ESTADO_REGANDO] = "REGANDO (riego en curso)",
    [ESTADO_ALERTA]  = "ALERTA: se requiere riego pero no hay agua disponible",
};

static char buf[192];

static void enviar(const char *texto)
{
    uart_puts(texto);
}

static void inicializar_adc(void)
{
    adc_oneshot_unit_handle_t handle;
    adc_oneshot_unit_init_cfg_t cfg_unidad = { .unit_id = ADC_UNIT_1 };
    ESP_ERROR_CHECK(adc_oneshot_new_unit(&cfg_unidad, &handle));

    adc_oneshot_chan_cfg_t cfg_canal = {
        .atten    = ADC_ATTEN_DB_12,         /* rango completo ~0..3,3 V */
        .bitwidth = ADC_BITWIDTH_DEFAULT,    /* 12 bits: 0..4095         */
    };
    ESP_ERROR_CHECK(adc_oneshot_config_channel(handle, CANAL_SUELO, &cfg_canal));
    ESP_ERROR_CHECK(adc_oneshot_config_channel(handle, CANAL_AGUA,  &cfg_canal));

    adc_guardar_handle(handle);              /* se lo pasamos al asm */
}

static void inicializar_led(void)
{
    /* Pone el pad en funcion GPIO (IO_MUX / matriz GPIO). Desde aqui el pin
     * se maneja solo con registros desde gpio.S */
    gpio_reset_pin(PIN_LED_RIEGO);
    configurar_gpio_asm(PIN_LED_RIEGO);
    salida_bajo_asm(PIN_LED_RIEGO);
}

/* Porcentajes aproximados sobre el rango del ADC (no calibrados).
 * YL-38: mas seco = raw mayor, por eso la humedad se invierte. */
static int humedad_pct(int suelo) { return (ADC_MAX - suelo) * 100 / ADC_MAX; }
static int agua_pct(int agua)     { return agua * 100 / ADC_MAX; }

static void mostrar_lecturas(int suelo, int agua, int seco, int hay_agua, int estado)
{
    snprintf(buf, sizeof buf,
             "[LECTURA] Humedad suelo: %d%% (raw %d, %s) | Agua: %d%% (raw %d, %s)"
             " | Estado: %s\r\n",
             humedad_pct(suelo), suelo, seco ? "SECO" : "HUMEDO",
             agua_pct(agua), agua, hay_agua ? "CON AGUA" : "SIN AGUA",
             DESC_ESTADO[estado]);
    enviar(buf);
}

static void aviso_alerta(void)
{
    enviar("[ALERTA] !!! Se requiere riego pero NO hay agua disponible. "
           "Rellenar el deposito.\r\n");
}

void app_main(void)
{
    inicializar_led();
    inicializar_adc();

    /* Tiempo para que el host termine de enumerar el USB y abra la terminal */
    vTaskDelay(pdMS_TO_TICKS(1500));

    enviar("\r\n=========== SISTEMA DE RIEGO AUTOMATICO ===========\r\n");

    /* ---------- Lectura inicial: condicion de partida ---------- */
    int suelo = promedio_muestras(CANAL_SUELO);
    int agua  = promedio_muestras(CANAL_AGUA);
    if (suelo < 0 || agua < 0) {
        enviar("[ERROR] No se pudo leer el ADC en el arranque\r\n");
        suelo = suelo < 0 ? 0 : suelo;
        agua  = agua  < 0 ? 0 : agua;
    }
    /* Sin historia previa: se toma el punto medio de cada histeresis */
    int seco = suelo > (SUELO_SECO_SOBRE + SUELO_HUMEDO_BAJO) / 2;
    int hay_agua = agua > (AGUA_HAY_SOBRE + AGUA_NO_HAY_BAJO) / 2;

    snprintf(buf, sizeof buf,
             "[INICIO] Humedad de suelo: %s (%d%%, raw %d)\r\n"
             "[INICIO] Disponibilidad de agua: %s (%d%%, raw %d)\r\n",
             seco ? "SECO" : "HUMEDO", humedad_pct(suelo), suelo,
             hay_agua ? "CON AGUA" : "SIN AGUA", agua_pct(agua), agua);
    enviar(buf);

    int estado = decidir_estado(seco, hay_agua);
    snprintf(buf, sizeof buf, "[INICIO] Estado inicial: %s\r\n", DESC_ESTADO[estado]);
    enviar(buf);
    if (estado == ESTADO_ALERTA) {
        aviso_alerta();
    }

    /* ---------- Funcionamiento normal ---------- */
    int led_encendido = 0;
    unsigned tick = 0;
    unsigned ticks_en_alerta = 0;

    while (1) {
        /* --- Muestreo periodico (cada 3 s), reporte y decision combinada --- */
        if (tick % TICKS_MUESTREO == 0) {
            int s = promedio_muestras(CANAL_SUELO);
            int a = promedio_muestras(CANAL_AGUA);
            if (s < 0 || a < 0) {
                enviar("[ERROR] Fallo la lectura del ADC\r\n");
            } else {
                suelo = s;
                agua  = a;
                int agua_antes = hay_agua;
                seco     = evaluar_umbral(suelo, SUELO_SECO_SOBRE, SUELO_HUMEDO_BAJO, seco);
                hay_agua = evaluar_umbral(agua,  AGUA_HAY_SOBRE,   AGUA_NO_HAY_BAJO, hay_agua);

                int nuevo = decidir_estado(seco, hay_agua);

                mostrar_lecturas(suelo, agua, seco, hay_agua, nuevo);

                if (nuevo != estado) {
                    snprintf(buf, sizeof buf, "[TRANSICION] %s  ->  %s\r\n",
                             DESC_ESTADO[estado], DESC_ESTADO[nuevo]);
                    enviar(buf);
                    estado = nuevo;
                    ticks_en_alerta = 0;
                    if (estado == ESTADO_ALERTA) {
                        aviso_alerta();
                    }
                } else if (estado == ESTADO_REPOSO && agua_antes != hay_agua) {
                    /* En reposo el agua no cambia la decision: solo se informa */
                    snprintf(buf, sizeof buf,
                             "[INFO] Nivel de agua: %s (sin efecto, suelo humedo)\r\n",
                             hay_agua ? "CON AGUA" : "SIN AGUA");
                    enviar(buf);
                }
            }
        }

        /* --- Indicador LED segun el estado --- */
        switch (estado) {
        case ESTADO_REGANDO:                 /* fijo: riego en curso */
            led_encendido = 1;
            break;
        case ESTADO_ALERTA:                  /* parpadeo: atencion del usuario */
            if (tick % TICKS_PARPADEO == 0) {
                led_encendido = !led_encendido;
            }
            if (++ticks_en_alerta % TICKS_RECORDATORIO == 0) {
                aviso_alerta();
            }
            break;
        default:                             /* reposo: apagado */
            led_encendido = 0;
            break;
        }
        if (led_encendido) {
            salida_alto_asm(PIN_LED_RIEGO);
        } else {
            salida_bajo_asm(PIN_LED_RIEGO);
        }

        tick++;
        vTaskDelay(pdMS_TO_TICKS(TICK_MS));
    }
}
