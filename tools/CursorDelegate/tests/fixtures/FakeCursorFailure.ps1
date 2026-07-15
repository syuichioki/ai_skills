# 結合テストで失敗resultと非0終了コードを再現します。追加引数はPowerShell自動変数$argsへ受け取ります。
Write-Output '{"type":"system","subtype":"init","model":"Fake Cursor"}'
Write-Output '{"type":"result","subtype":"error","result":"simulated failure"}'
exit 5
