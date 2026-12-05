#!/usr/bin/env bash

show_disk_inventory() {
    log_info "Инвентаризация блочных устройств. Никаких изменений дисков не выполняется."
    printf '\n'
    lsblk -e 7 -o NAME,PATH,TYPE,SIZE,MODEL,SERIAL,TRAN,RM,RO,FSTYPE,MOUNTPOINTS
    printf '\n'

    log_warn "Это диагностический список, а не список разрешённых для RAID дисков."
    log_warn "Классификатор безопасных кандидатов и проверка всех holders/ancestors будут реализованы до включения операций разметки."
}

show_next_steps() {
    printf '\n%s\n' 'Предварительные проверки завершены.'
    printf '%s\n' 'На этом этапе не создавались разделы и RAID, не устанавливался PostgreSQL.'
    printf '%s\n\n' 'Следующий этап разработки: безопасная классификация дисков и интерактивный выбор RAID-схемы.'
}
