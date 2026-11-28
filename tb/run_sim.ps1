# run_sim.ps1 : T8 — полный прогон системного TB tb_soc (smoke 008-soc).
#
# Шаги:
#  1) vivado (batch) integracion vivado/check_elab.tcl — пересчитать проект,
#     обновить sources sim_1 (tb/*.sv, tb/*.v, прошивка), пересоздать скрипты
#     xsim (launch_simulation -scripts_only);
#  2) compile.bat + elaborate.bat в xsim/ — собрать snapshot tb_soc_behav;
#  3) xsim tb_soc_behav -tclbatch tb/run_sim.tcl — запустить, exit код = PASS(0)/FAIL(1).
#
# Использование (workdir = soc/008-soc):
#   powershell -ExecutionPolicy Bypass -File tb/run_sim.ps1

$ErrorActionPreference = 'Stop'
$viv  = "$env:ProgramFiles\Xilinx\Vivado\2024.2\bin"
if (-not (Test-Path $viv)) { $viv = 'C:\Xilinx\Vivado\2024.2\bin' }
$env:PATH = "$viv;$env:PATH"

$root = Split-Path -Parent $PSScriptRoot
$xsim = Join-Path $root 'vivado\soc_008\soc_008.sim\sim_1\behav\xsim'
# TCL-интерпретатор не любит обратные слэши в -tclbatch (экранирование) — прямые
$tcl  = (Join-Path $root 'tb\run_sim.tcl').Replace('\', '/')

function Step([string]$name, [string]$cmd) {
    Write-Host "==> $name"
    cmd /c "call $cmd"
    if ($LASTEXITCODE -ne 0) { throw "$name failed (exit $LASTEXITCODE)" }
}

Write-Host "==> check_elab (project refresh + script regen)"
& "$viv\vivado.bat" -mode batch -source (Join-Path $root 'vivado\check_elab.tcl') -nolog -nojournal
if ($LASTEXITCODE -ne 0) { throw 'check_elab failed' }

Push-Location $xsim
try {
    Step 'compile'    'compile.bat'
    Step 'elaborate'  'elaborate.bat'

    Write-Host '==> run xsim'
    & "$viv\xsim.bat" tb_soc_behav -tclbatch $tcl -log run_sim.log
    $code = $LASTEXITCODE

    $log = Join-Path $xsim 'run_sim.log'
    if (Test-Path $log) {
        Write-Host '--- tail run_sim.log ---'
        Get-Content $log -Tail 60 | ForEach-Object { Write-Host $_ }
    }
    Write-Host "==> xsim exit code: $code"
    return $code
} finally {
    Pop-Location
}