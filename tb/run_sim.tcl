# run_sim.tcl : T8 — прогнать поведенческую симуляцию snapshot tb_soc_behav,
# распечатать результат (его печатает сам TB) и выйти.
#
# Запуск (из xsim-каталога, куда собраны compile/elaborate):
#   xsim tb_soc_behav -tclbatch tb/run_sim.tcl -log run_sim.log
#
# после создания snapshot: запуск выходит через $finish из TB (PASS->0, FAIL->1),
# а `run all` просто ждёт завершения.

run all
quit