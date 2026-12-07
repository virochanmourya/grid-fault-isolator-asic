# Teensy 4.0 front end

`teensy/teensy_frontend/` samples the voltage divider and the two CTs and sends framed samples (1 Mbaud) to the
metering core on board A (JA3 / `teensy_rx`, see `fpga/demo/lora_node_demo.xdc`). Copied unchanged from the metering-core
project, which has the host tests and the design notes; comments that cite `SPEC` sections, `NOTES.md` or
`firmware/esp32/` refer to that project, not to files here.

Build (arduino-cli with core `teensy:avr@1.62.0`); the `default` variant reads the real sensors:

```
bash teensy/build_teensy.sh default
```
