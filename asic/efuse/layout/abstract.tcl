# LEF abstract of efuse_bank24 for the chip flow (run in the build directory after build.sh; run_magic.sh <dir> abstract.tcl)
# Pin uses / directions: VDD power, VSS ground, VPP inout signal (wide special route on the chip), Q output, rest input.
addpath $::env(PDKPATH)/libs.ref/gf180mcu_fd_pr/mag
load efuse_bank24
select top cell
foreach p [port first] {}
set i [port first]
while {$i >= 0} {
  set n [port $i name]
  if {$n == "VDD"} { port $i use power; port $i class bidirectional
  } elseif {$n == "VSS"} { port $i use ground; port $i class bidirectional
  } elseif {$n == "VPP"} { port $i use signal; port $i class bidirectional
  } elseif {$n == "Q"} { port $i use signal; port $i class output
  } else { port $i use signal; port $i class input }
  set i [port $i next]
}
property LEFclass BLOCK
lef write efuse_bank24.lef -hide
quit -noprompt
