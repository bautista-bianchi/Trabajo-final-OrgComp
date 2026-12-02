idf_component_register(
    SRCS "main.c" "gpio.S" "uart.S" "adc.S" "logica.S"
    INCLUDE_DIRS "."
    PRIV_REQUIRES esp_adc esp_driver_gpio freertos
)
