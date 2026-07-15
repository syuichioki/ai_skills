# 結合テストでCursor CLIの代わりに確認済み形式のJSONLだけを出力します。
Write-Output '{"type":"system","subtype":"init","model":"Fake Cursor"}'
Write-Output '{"type":"tool_call","subtype":"started","tool_call":{"globToolCall":{"args":{"globPattern":"*.cs"}}}}'
Write-Output '{"type":"result","subtype":"success","result":"simulated success"}'
exit 0
