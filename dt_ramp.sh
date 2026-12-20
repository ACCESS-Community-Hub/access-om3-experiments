#!/usr/bin/env bash
# payu `init` userscript for MC_8km_jra_iaf-test2: ramp the MOM6 baroclinic
# time step with the payu run counter, as in MC_8km_jra_ryf-test2.
#
# For run N it sets
#   - DT in MOM_input and the coupling interval (first "@<s>" line) in
#     nuopc.runseq to the same value. CICE has no dt in ice_in, so it follows
#     the coupling interval. MOM6 cannot step past a coupling interval, so DT
#     only helps if the "@" interval changes with it. Both files are copied
#     into work/ at setup, after this script runs, so they apply to run N.
#   - stop_n and restart_n (= stop_n, restart_option = nmonths, as in test2/
#     test3) in nuopc.runconfig for run N+1. payu reads nuopc.runconfig in
#     init_models(), BEFORE this script runs, so an edit here only affects
#     the next run. So the "Run N" runlog commit shows run N+1's stop_n.
#
#   run  0-1 : DT 400 @400, 1 month   (cold start at 400: watch truncations)
#   run  2   : DT 400 @400, 2 months
#   run  3+  : DT 900 @900, 4 months (2026-12-05: user chose to try DT 900;
#              DT_TRACER_ADVECT 1200 then acts as 900 s, the largest multiple
#              of the coupling interval <= 1200; DT_THERM 3600 = 4 x 900).
#              Run 3 stop_n/restart_n (4) set by hand in nuopc.runconfig,
#              since run 2 had already written 2 for it.
#   run  8+  : DT 720 @720, 4 months, ndtd 3 (2026-12-06: user chose DT 720 after
#              20 months at DT 900 gave CFL truncations, max CFL 0.59, at shallow
#              Arctic straits; at 720 those events peak near 0.475. Tracer advection
#              step becomes 720 s; DT_THERM 3600 = 5 x 720).
#   run  9+  : DT 720 @720, 3 months (2026-12-07: run 8, 121 days, used 4:50 of the
#              5:00 walltime cap; 3-month runs leave margin until the faster MPI 5
#              build arrives). Run 9 stop_n/restart_n (3) set by hand in nuopc.runconfig.
#   Run 0 stop_n/restart_n (1) is preset in the committed nuopc.runconfig.
#   run 33   : CICE ndtd 4 (2026-12-13: first run 33 crashed on 1966-06-24 with a CICE
#              thermo energy conservation abort at the Ob Gulf mouth, 73.1N 72.7E;
#              rerun from restart032 with a different ice dynamics substep to change
#              the trajectory). All other runs from 8 on: ndtd 3. ice_in is set here
#              for run N; if payu reads ice_in before this script, it lags one run.
#   run 38   : DT 600 @600 (2026-12-14: first run 38 stopped on 1967-09-20 with MOM6
#              MAXTRUNC, 975 truncations at Fury & Hecla Strait 82.69W 69.72N, CFL 0.5;
#              rerun from restart037 at DT 600 for this run only, DT 720 again from run 39).
#              DT_TRACER_ADVECT is 1200 s at DT 600; DT_THERM 3600 = 6 x 600.
#   run 61   : DT 600 @600 (2026-12-21: first run 61 crashed on 1973-06-05 with a CICE
#              thermo energy conservation abort (cat 1 near-vanished) in Ungava Bay,
#              58.8N 69.5W, like run 33; rerun from restart060 at DT 600 for this run only).
#
# DT divides DT_THERM = 3600 s. At DT 900 the actual tracer advection step is 900 s.
# Safe to run several times per run: it only sets values from the schedule.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

run=${PAYU_CURRENT_RUN:-}
if [[ -z "$run" ]]; then
    # payu sets this for userscripts; if not, count archived outputs
    run=$(ls -d archive/output[0-9]* 2>/dev/null | wc -l)
fi

# Year-end stop (user, 2026-12-15): no model run may still be going after 2026-12-31.
# Runs are capped at 5 h walltime, so refuse to START a run after 31 Dec 19:00 AEDT.
# Explicit +1100 offset so a container without tzdata cannot shift the cutoff.
cutoff=$(date -d '2026-12-31 19:00 +1100' +%s)
if (( $(date +%s) > cutoff )); then
    echo "dt_ramp.sh: past 2026-12-31 19:00 AEDT: not starting run $run (year-end stop); chain ends here" >&2
    echo "$(date '+%F %T') run=$run REFUSED: year-end stop" >> dt_ramp.log
    exit 1
fi

dt_for()   { local n=$1; if (( n <= 2 )); then echo 400; elif (( n <= 7 )); then echo 900; elif (( n == 38 || n == 61 )); then echo 600; else echo 720; fi; }
nmon_for() { local n=$1; if (( n <= 1 )); then echo 1; elif (( n <= 2 )); then echo 2; elif (( n <= 8 )); then echo 4; else echo 3; fi; }

ndtd_for() { local n=$1; if (( n == 33 )); then echo 4; else echo 3; fi; }

dt=$(dt_for "$run")
ndtd=$(ndtd_for "$run")
cur_ndtd=$(awk '$1=="ndtd" && $2=="=" {print $3; exit}' ice_in)
nmon_next=$(nmon_for $((run + 1)))

cur_dt=$(awk '$1=="DT" && $2=="=" {print $3; exit}' MOM_input)
cur_cpl=$(awk '/^@[0-9]+$/ {print substr($0,2); exit}' nuopc.runseq)
cur_n=$(awk '$1=="stop_n" && $2=="=" {print $3; exit}' nuopc.runconfig)

# all DT values are 5 characters wide ("400.0"), so the column alignment is kept
sed -i -E "s/^DT = [0-9.]+( +!)/DT = ${dt}.0\1/" MOM_input
sed -i -E "0,/^@[0-9]+$/s//@${dt}/" nuopc.runseq
sed -i -E "s/^( +stop_n = )[0-9]+$/\1${nmon_next}/" nuopc.runconfig
# keep restart_n = stop_n (monthly units), as test2 and test3 did
sed -i -E "s/^( +restart_n = )-?[0-9]+$/\1${nmon_next}/; s/^( +restart_option = )[a-z]+$/\1nmonths/" nuopc.runconfig
sed -i -E "s/^( +ndtd = )[0-9]+$/\1${ndtd}/" ice_in
new_ndtd=$(awk '$1=="ndtd" && $2=="=" {print $3; exit}' ice_in)
if [[ "$new_ndtd" != "$ndtd" ]]; then
    echo "dt_ramp.sh: failed to set ice_in ndtd=${ndtd} (have $new_ndtd)" >&2
    exit 1
fi

new_dt=$(awk '$1=="DT" && $2=="=" {print $3; exit}' MOM_input)
new_cpl=$(awk '/^@[0-9]+$/ {print substr($0,2); exit}' nuopc.runseq)
new_n=$(awk '$1=="stop_n" && $2=="=" {print $3; exit}' nuopc.runconfig)
new_rn=$(awk '$1=="restart_n" && $2=="=" {print $3; exit}' nuopc.runconfig)
new_ro=$(awk '$1=="restart_option" && $2=="=" {print $3; exit}' nuopc.runconfig)
if [[ "$new_dt" != "${dt}.0" || "$new_cpl" != "$dt" || "$new_n" != "$nmon_next" || "$new_rn" != "$nmon_next" || "$new_ro" != "nmonths" ]]; then
    echo "dt_ramp.sh: failed to set DT=${dt} @${dt} stop_n(next)=${nmon_next}" \
         "(have DT=$new_dt @$new_cpl stop_n=$new_n)" >&2
    exit 1
fi

msg="$(date '+%F %T') run=$run DT ${cur_dt}->${new_dt} @${cur_cpl}->@${new_cpl} stop_n(for run $((run + 1))) ${cur_n}->${new_n} restart_n=${new_rn} ${new_ro} ndtd ${cur_ndtd}->${new_ndtd}"
echo "dt_ramp.sh: $msg"
echo "$msg" >> dt_ramp.log
