#!/usr/bin/env bash
# payu `init` userscript for MC_8km_jra_iaf-test3-GLBc0p08: ramp the MOM6 baroclinic
# time step with the payu run counter (as MC_8km_jra_iaf-test2, without its DT 900 step).
#
# For run N it sets
#   - DT in MOM_input and the coupling interval (first "@<s>" line) in
#     nuopc.runseq to the same value (MOM6 cannot step past a coupling interval),
#     and CICE ndtd in ice_in (ice dynamics/advection step = DT/ndtd: 200 s at
#     DT 400, 240 s at DT 720, as in test2). These files are copied into work/
#     at setup, after this script runs, so they apply to run N.
#   - stop_n and restart_n (= stop_n, restart_option = nmonths) in nuopc.runconfig
#     for run N+1: payu reads nuopc.runconfig in init_models(), BEFORE this
#     script runs, so an edit here only affects the next run. The "Run N" runlog
#     commit therefore shows run N+1's stop_n.
#
#   run  0-1 : DT 400 @400, ndtd 2, 1 month   (cold start: watch truncations)
#   run  2   : DT 400 @400, ndtd 2, 2 months  (-> 4 months at DT 400)
#   run  3+  : was DT 720 @720, ndtd 3, 3 months. 2026-12-11: run 3 (first at DT 720)
#              blew up ~12 Jun 1958 (SSH ~1e52 in the open ACC, 42-47E 54S), so the
#              user chose to stay at DT 400 @400, ndtd 2. At DT 400 a model day takes
#              ~3.1 min (+12 min per run), so 3 months (~4.9 h) is too close to the 5 h
#              cap: 2-month runs instead. Run 3 stop_n/restart_n (2) set by hand.
#   run  5+  : 2026-12-11 user: try DT 600 @600, ndtd 3 (ice dyn step 200 s, as at
#              DT 400), 3-month runs (~3.9 h est.). If it blows up: payu sweep and
#              resume from the last restart at DT 400. Run 5 stop_n/restart_n (3) set by hand.
#              2026-12-11: run 5 at DT 600 blew up ~20 Oct 1958 ("extreme surface values" at one
#              point on the Belize coast, 87.6W 17.3N, D 10 m, SSH -11 m; truncations only
#              there, from 2 Sep). Back to DT 400 @400, ndtd 2, 2-month runs from run 5 on.
#              Run 5 stop_n/restart_n (2) set by hand.
#   run 11   : 2026-12-14: run 11 (Sep-Oct 1959) at DT 400 stopped on 9 Sep 1959 (MAXTRUNC 1000:
#              1413 truncations in one day at 1.5W 69.85S, Fimbul Ice Shelf front, top 2 layers,
#              u ~4.1 m/s, under sea ice). User: rerun run 11 at DT 300 @300, ndtd 2 (ice dyn
#              150 s) to get past the event, then back to DT 400 from run 12. A 2-month run
#              at DT 300 is est. ~4.2 h (cap 5 h).
#   run 13+  : 2026-12-15: run 13 (Jan-Feb 1960) at DT 400 stopped on 11 Jan 1960 (MAXTRUNC: 1359
#              truncations in one day at ~163.4E 56.06N off east Kamchatka, full depth, u ~6.6 m/s).
#              Second DT 400 event in 4 months, so the user chose DT 300 @300, ndtd 2 (as GFDL) for
#              all remaining runs (13-24, to Dec 1961), 2-month runs (~4.1 h each). Charged to x77.
#              Later the same day the user preferred DT 400 on x77: run 13 stays at DT 300 (DT 400
#              from the same restart repeats the 11 Jan 1960 event), DT 400 @400 again from run 14.
#   run 20+  : 2026-12-22: from run 18 on the prerelease build access-om3/pr310-1 (OpenMPI 5.0.8) runs
#              ~2.5 min/model day at DT 400 (old build ~3.0), so 3-month runs (~4.0-4.3 h) fit the 5 h cap.
#              User: 3-month runs from run 20 (Mar 1961). Run 20 stop_n/restart_n (3) set by hand.
#              A DT 300 fallback run would NOT fit in 3 months (~5.1 h): give such a run 2 months.
#   Run 0 stop_n/restart_n (1) is preset in the committed nuopc.runconfig.
#
# Only acts in the model job itself (PBS job name = config.yaml jobname). payu's
# collate/postscript jobs also run this script, with the previous run number, and
# on 2026-12-11 01:58 run 2's one reset DT to 400 in the control dir 7 s after
# run 3 had set it to 720.
#
# DT divides DT_THERM = 3600 s. With TRADV_SPANS_COUPLING the actual tracer
# advection step is the largest multiple of the coupling interval <= 1200 s
# (1200 s at DT 400, 720 s at DT 720).
# Safe to run several times per run: it only sets values from the schedule.
set -euo pipefail

cd "$(dirname "$(readlink -f "$0")")"

model_job=$(awk '$1=="jobname:" {print $2; exit}' config.yaml)
if [[ -n "${PBS_JOBNAME:-}" && "${PBS_JOBNAME}" != "$model_job" ]]; then
    echo "dt_ramp.sh: not the model job (PBS_JOBNAME=${PBS_JOBNAME}), nothing to do"
    exit 0
fi

# 2026-12-22 user: keep the chain going on tm70 until the end of 2026 Q4, 31 Dec 23:00 AEDT.
# A model job must not start unless it can finish by then (2-month run ~3.3 h at DT 400,
# ~4.1 h at DT 300; 3-month runs from run 20 ~4.0-4.3 h on pr310-1: allow 4.5 h). Failing here, at payu setup, stops the chain before mpirun.
cutoff=$(date -d '2026-12-31 23:00 +1100' +%s)
if [[ "${PBS_JOBNAME:-}" == "$model_job" ]] && (( $(date +%s) + 4*3600 + 1800 > cutoff )); then
    echo "dt_ramp.sh: $(date '+%F %T') too close to the 2026-12-31 23:00 AEDT cutoff: stopping the chain" >&2
    echo "$(date '+%F %T') cutoff reached: chain stopped before run ${PAYU_CURRENT_RUN:-?}" >> dt_ramp.log
    exit 1
fi

run=${PAYU_CURRENT_RUN:-}
if [[ -z "$run" ]]; then
    # payu sets this for userscripts; if not, count archived outputs
    run=$(ls -d archive/output[0-9]* 2>/dev/null | wc -l)
fi

dt_for()   { if (( $1 == 11 || $1 == 13 )); then echo 300; else echo 400; fi; }
ndtd_for() { echo 2; }
nmon_for() { local n=$1; if (( n <= 1 )); then echo 1; elif (( n <= 19 )); then echo 2; else echo 3; fi; }

dt=$(dt_for "$run")
ndtd=$(ndtd_for "$run")
nmon_next=$(nmon_for $((run + 1)))

cur_dt=$(awk '$1=="DT" && $2=="=" {print $3; exit}' MOM_input)
cur_cpl=$(awk '/^@[0-9]+$/ {print substr($0,2); exit}' nuopc.runseq)
cur_ndtd=$(awk '$1=="ndtd" && $2=="=" {print $3; exit}' ice_in)
cur_n=$(awk '$1=="stop_n" && $2=="=" {print $3; exit}' nuopc.runconfig)

# all DT values are 5 characters wide ("400.0"), so the column alignment is kept
sed -i -E "s/^DT = [0-9.]+( +!)/DT = ${dt}.0\1/" MOM_input
sed -i -E "0,/^@[0-9]+$/s//@${dt}/" nuopc.runseq
sed -i -E "s/^( +ndtd = )[0-9]+$/\1${ndtd}/" ice_in
sed -i -E "s/^( +stop_n = )[0-9]+$/\1${nmon_next}/" nuopc.runconfig
sed -i -E "s/^( +restart_n = )-?[0-9]+$/\1${nmon_next}/; s/^( +restart_option = )[a-z]+$/\1nmonths/" nuopc.runconfig

new_dt=$(awk '$1=="DT" && $2=="=" {print $3; exit}' MOM_input)
new_cpl=$(awk '/^@[0-9]+$/ {print substr($0,2); exit}' nuopc.runseq)
new_ndtd=$(awk '$1=="ndtd" && $2=="=" {print $3; exit}' ice_in)
new_n=$(awk '$1=="stop_n" && $2=="=" {print $3; exit}' nuopc.runconfig)
new_rn=$(awk '$1=="restart_n" && $2=="=" {print $3; exit}' nuopc.runconfig)
new_ro=$(awk '$1=="restart_option" && $2=="=" {print $3; exit}' nuopc.runconfig)
if [[ "$new_dt" != "${dt}.0" || "$new_cpl" != "$dt" || "$new_ndtd" != "$ndtd" || "$new_n" != "$nmon_next" || "$new_rn" != "$nmon_next" || "$new_ro" != "nmonths" ]]; then
    echo "dt_ramp.sh: failed to set DT=${dt} @${dt} ndtd=${ndtd} stop_n(next)=${nmon_next}" \
         "(have DT=$new_dt @$new_cpl ndtd=$new_ndtd stop_n=$new_n)" >&2
    exit 1
fi

msg="$(date '+%F %T') run=$run DT ${cur_dt}->${new_dt} @${cur_cpl}->@${new_cpl} ndtd ${cur_ndtd}->${new_ndtd} stop_n(for run $((run + 1))) ${cur_n}->${new_n} restart_n=${new_rn} ${new_ro}"
echo "dt_ramp.sh: $msg"
echo "$msg" >> dt_ramp.log
