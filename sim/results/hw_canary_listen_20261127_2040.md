
## Idle canary listen (2026-11-27 20:32), 10 min per profile, no traffic

HW-MEASURED, bring-up bitstream (tag paper-build-20261127, md5 18ed8794 A / c3360bfa B); nobody touches the boards during the listen.

### LoRa SF7, 10 min
- A: canary 4 -> 4, RX re-sends 0 -> 0, RX err 0 -> 0, TX err 0 -> 0
  - no C/K lines
- B: canary 0 -> 0, RX re-sends 0 -> 0, RX err 0 -> 1, TX err 0 -> 0
  - no C/K lines
### FSK 50 kb/s, 10 min
- A: canary 4 -> 4, RX re-sends 0 -> 0, RX err 0 -> 0, TX err 0 -> 0
  - no C/K lines
- B: canary 0 -> 0, RX re-sends 0 -> 0, RX err 1 -> 1, TX err 0 -> 0
  - no C/K lines
