# Proyecto 17 – Sistema de riego automático

ESP32-C3 (SuperMini) + sensor de humedad de suelo YL-38 + sensor de nivel de agua.
El sistema decide **combinando ambos sensores** si corresponde regar, y lo informa
por la terminal serie de la PC.

## 1. Conexiones

| Componente         | Pin del módulo | ESP32-C3              |
|--------------------|----------------|-----------------------|
| YL-38              | VCC / GND      | 3V3 / GND             |
| YL-38              | AO             | **GPIO0** (ADC1_CH0)  |
| YL-38              | DO             | sin conectar          |
| Water sensor       | + / –          | 3V3 / GND             |
| Water sensor       | S              | **GPIO1** (ADC1_CH1)  |
| LED de riego       | ánodo          | **GPIO4** → 220 Ω → LED → GND |

## 2. Compilar, grabar y monitorear

```bash
. ~/esp/esp-idf/export.sh
cd ~/mis_proyectos/mi_proyecto_esp32c3_asm
idf.py build
idf.py -p /dev/ttyACM0 flash monitor      # salir del monitor: Ctrl+]
```

No hace falta escribir nada en la terminal: el sistema informa solo, cada 3 s.

## 3. Funcionamiento

| Suelo  | Agua     | Estado    | LED       | Mensaje |
|--------|----------|-----------|-----------|---------|
| húmedo | cualquiera | REPOSO  | apagado   | `HUMEDAD ADECUADA, EN REPOSO` |
| seco   | con agua | REGANDO   | fijo      | `REGANDO (riego en curso)` |
| seco   | sin agua | ALERTA    | parpadea  | `ALERTA: se requiere riego pero no hay agua disponible` (se repite cada 10 s) |

- **Inicio**: lectura inicial de ambos sensores y reporte de humedad (SECO/HUMEDO),
  agua (CON AGUA/SIN AGUA) y estado de partida.
- **Funcionamiento normal**: cada 3 s se promedian 8 lecturas de cada sensor, se
  clasifican con histéresis y se decide el estado. En cada muestreo se imprime una
  línea `[LECTURA]` con el nivel de humedad, el nivel de agua y el estado actual.
- Cuando el estado cambia se avisa además con una línea de **transición**, por ejemplo:
  `[TRANSICION] REGANDO (riego en curso)  ->  HUMEDAD ADECUADA, EN REPOSO`
- En REPOSO, un cambio del agua no cambia el estado (solo se informa como `[INFO]`).
- Los porcentajes son aproximados: se calculan sobre el rango del ADC (0–4095) y no
  están calibrados. Humedad % = `(4095 − raw) · 100 / 4095`, invertido porque en el
  YL-38 más seco da un valor más alto. Agua % = `raw · 100 / 4095`. La decisión se toma
  con los valores crudos y los umbrales.

Ejemplo de salida:
```
=========== SISTEMA DE RIEGO AUTOMATICO ===========
[INICIO] Humedad de suelo: SECO (16%, raw 3410)
[INICIO] Disponibilidad de agua: SIN AGUA (0%, raw 12)
[INICIO] Estado inicial: ALERTA: se requiere riego pero no hay agua disponible
[ALERTA] !!! Se requiere riego pero NO hay agua disponible. Rellenar el deposito.
[LECTURA] Humedad suelo: 16% (raw 3405, SECO) | Agua: 0% (raw 15, SIN AGUA) | Estado: ALERTA: se requiere riego pero no hay agua disponible
[LECTURA] Humedad suelo: 16% (raw 3398, SECO) | Agua: 61% (raw 2520, CON AGUA) | Estado: REGANDO (riego en curso)
[TRANSICION] ALERTA: se requiere riego ...  ->  REGANDO (riego en curso)
[LECTURA] Humedad suelo: 45% (raw 2240, HUMEDO) | Agua: 61% (raw 2510, CON AGUA) | Estado: HUMEDAD ADECUADA, EN REPOSO
[TRANSICION] REGANDO (riego en curso)  ->  HUMEDAD ADECUADA, EN REPOSO
```

### Calibración
Umbrales en `main/main.c` (valores crudos 0–4095):

| Sensor | Activo si mayor a | Inactivo si menor a |
|--------|-------------------|---------------------|
| Suelo (SECO)  | `SUELO_SECO_SOBRE` = 2800 | `SUELO_HUMEDO_BAJO` = 2400 |
| Agua (CON AGUA) | `AGUA_HAY_SOBRE` = 1000 | `AGUA_NO_HAY_BAJO` = 600 |

En el YL-38, **más seco = valor más alto**. Poner la sonda en tierra seca y luego
húmeda, anotar los `raw` de las líneas `[LECTURA]` y ubicar los umbrales entre ambos dejando una
banda de histéresis. Lo mismo con el sensor de agua (fuera / dentro del vaso).

## 4. Estructura y división C / Assembler

```
main/riego.h     interfaz común (pines, estados, prototipos)
main/main.c      C   – inicialización, temporización, máquina de estados, mensajes
main/gpio.S      ASM – driver GPIO por registros
main/uart.S      ASM – puerto serie por registros (uart_send / uart_puts / uart_receive)
main/adc.S       ASM – lectura del ADC con el handle creado en C
main/logica.S    ASM – promedio, histéresis y decisión de riego
```

### Assembler

**gpio.S – GPIO del LED.**
- *Acceso al hardware*: son tres registros mapeados en memoria (`GPIO_ENABLE_REG`,
  `GPIO_OUT_W1TS_REG`, `GPIO_OUT_W1TC_REG`, base `0x60004000`). En assembler el
  acceso es directo, con un `sw` a la dirección.
- *Rendimiento*: W1TS/W1TC cambian un solo bit de forma atómica, en 4–5 instrucciones
  y sin llamar a funciones del sistema.
- *Reutilización*: las funciones reciben el número de pin, así que sirven para
  cualquier GPIO. Se basan en `Drivers_outs.S` de la práctica.

**uart.S – comunicación con la PC.**
- *Funcionalidad*: enviar un byte, enviar un string y recibir un byte sin bloquear.
  Es la misma interfaz que la práctica 11.
- *Acceso al hardware*: es *polling* sobre registros de estado y de datos. La lógica
  es corta, depende de bits concretos y en assembler se ve exactamente qué registro
  se lee y qué bit se prueba.
- *Detalle de la placa*: la SuperMini no tiene conversor USB-serie. El cable USB llega
  al periférico interno **USB-Serial/JTAG** (`0x60043000`), que la PC ve como
  `/dev/ttyACM0`, y es lo que se usa por defecto. Registros:
  - `EP1_REG` (+0x00): dato.
  - `EP1_CONF_REG` (+0x04):
    - bit 0, `WR_DONE`: envía el paquete.
    - bit 1, `IN_EP_DATA_FREE`: hay lugar para escribir.
    - bit 2, `OUT_EP_DATA_AVAIL`: hay un dato recibido.
- *Opción UART0 de la clase*: compilando con `USAR_UART0=1` se usa UART0
  (`0x60000000`), que sale por GPIO21 (TX) y GPIO20 (RX) y necesita un adaptador
  USB-UART. Los bits de estado se tomaron del Technical Reference Manual:
  - `UART_STATUS_REG` tiene `TXFIFO_CNT` en los bits 25:16 y `RXFIFO_CNT` en los
    bits 9:0.
  - Se espera mientras la FIFO TX tiene 126 bytes o más, y se considera que no hay
    dato si `RXFIFO_CNT == 0`.
  - Los bits 17 y 30 del enunciado del ejercicio no son banderas reales de lleno o
    vacío.
- *Robustez*: la espera de transmisión tiene un timeout. Si la PC no está leyendo,
  el byte se descarta y el control del riego sigue funcionando.

**adc.S – lectura del ADC.**
- *Acceso al hardware*: el ADC del C3 necesita calibración, arbitraje y configuración
  de atenuación. Eso lo resuelve el driver de ESP-IDF, al que se llama desde C, igual
  que en `ADC.S` de la clase.
- *Interfaz*: el assembler guarda el handle y hace cada lectura llamando a
  `adc_oneshot_read`. Muestra cómo armar los argumentos `a0`–`a2` según la ABI, usar
  la pila como buffer de salida (`mv a2, sp`) y revisar el código de error.

**logica.S – procesamiento y decisión.**
- `promedio_muestras` toma 8 lecturas y divide con `srli 3`. Según la temporización
  vista en clase, un desplazamiento tarda 1 ciclo y `div` entre 3 y 12. El promedio
  filtra el ruido del ADC y de las sondas.
- `evaluar_umbral` es un comparador con **histéresis** hecho con `blt`: con dos
  umbrales evita transiciones falsas cuando la lectura oscila cerca del límite.
- `decidir_estado` combina los dos sensores en una sola decisión con dos saltos
  condicionales. Es el núcleo del sistema; escrito así ocupa pocas instrucciones y se
  puede seguir paso a paso en la defensa.
- *Rendimiento*: son funciones hoja o casi hoja, que trabajan en registros y no usan
  memoria más allá de la pila.

### C

**main.c**
- *Drivers complejos*: `adc_oneshot_new_unit` / `adc_oneshot_config_channel` y
  `gpio_reset_pin`. En el C3, GPIO4 arranca como MTMS (JTAG) y para pasarlo a GPIO
  hay que configurar IO_MUX y la matriz GPIO. Hacerlo a mano en assembler agrega
  riesgo sin aportar nada a la lógica del proyecto.
- *Temporización*: `vTaskDelay` de FreeRTOS. Libera la CPU, mantiene contento al
  watchdog del sistema y da tiempos precisos. Un retardo por bucle en assembler no
  cumple ninguna de las tres cosas.
- *Máquina de estados y mensajes*: detectar transiciones, el reporte periódico de
  niveles, el parpadeo y el recordatorio de alerta. Es lógica de alto nivel que
  en C se lee como la especificación y se modifica fácil (umbrales en `#define`,
  textos en una tabla).
- *Formato de texto*: `snprintf` convierte los números a decimal. El string resultante
  se envía con `uart_puts`, que está en assembler.

### Interfaz entre los dos lenguajes
Todas las funciones ASM respetan la convención **ilp32**:
- Argumentos en `a0`–`a3` y retorno en `a0`.
- `t*` son temporales.
- `s*` y `ra` se guardan en la pila, con marcos de 16 bytes alineados como pide la
  ABI.

Los prototipos están en `riego.h`, que también incluye `logica.S` (los `.S` pasan por
el preprocesador). Así las constantes de estado son las mismas en C y en assembler.
