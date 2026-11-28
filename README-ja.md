# AirPods Fast Connect 1.1

Windows 11 / AutoHotkey v2用。Ctrl+Alt+PでAirPodsのA2DP接続を要求し、実接続とステレオ出力を確認して、必要な場合だけ既定の再生出力を変更します。成功時は無言。切断はiPhone側から行います。

## 1.1の変更点

- **別のPC（デスクトップ）でもそのまま使える**：起動時に、このPCでペアリング済みのAirPodsと、このPCでの出力IDを自動で探して`config.ini`に保存します。フォルダーをコピーして起動するだけです。
- **接続の取りこぼし対策**：接続要求が受理されたのに5秒たってもBluetoothがつながらない場合、同じ要求をもう一度だけ送ります（サービスのOFF→ONはしません）。`RetryMs`で変更、0で無効。
- **既定出力の切り替えをスクリプト内で実行**：Windowsのサウンド設定と同じ仕組み（IPolicyConfig）を直接呼ぶので、外部プログラムの起動待ちがなくなりました。失敗した場合だけ従来の`tools\SoundVolumeView.exe`を使います。
- **失敗時の通知に理由を表示**：「Bluetoothがオフ」「AirPodsに届かない（ケース内・圏外）」「このPCでペアリングされていない」などを表示します。
- トレイメニューに「AirPodsを再検出」を追加。

接続の仕組み（KSのワンショット再接続）はWindowsの設定画面の「接続」ボタンと同じ方式で、アプリから使える方法の中ではこれが最速です。1.0から変えていません。

## 使用

`AirPodsFastConnect.ahk`を起動します。接続、再検出、ログフォルダー、終了はトレイメニューからも操作できます。起動だけではBluetooth接続や既定出力を変更しません。重複起動と接続処理中の連打は無視します。

AirPodsのマイク／HFP／HSPは接続時に自動で無効にし、PC側のマイクを使う構成です。マイクの既定デバイスは変更しません。別のアプリが独自に選んでいる再生出力は、そのアプリ側で変更してください。

正常接続は、BluetoothのfConnected、対象アドレスのAudio Sinkアダプター、ACTIVEの出力、2チャンネルの共有ストリーム初期化、HFP/HSP無効、全再生ロールの既定出力を確認して判定します。API要求が受理されたことだけでは成功としません。既接続の場合は再接続要求を送りません。

## 別のPC（デスクトップ）で使う

1. そのPCでAirPodsを一度ペアリングする（設定 → Bluetoothとデバイス → デバイスの追加）。
2. AutoHotkey v2をインストールする：
   ```powershell
   winget install AutoHotkey.AutoHotkey
   ```
3. このフォルダーをまるごとコピーする（`AirPodsFastConnect-1.1.zip`を展開しても、GitHubからcloneしてもよい）。置き場所は`ドキュメント\AirPodsFastConnect`がおすすめ。`config.ini`は無くてよく、初回起動時に自動で作られます（項目は`config.example.ini`参照）。
4. そのフォルダーで次を実行する。AirPodsを検出して`config.ini`を書き換え、ログイン時の自動起動を登録して常駐を始めます。
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Install.ps1 -Start
   ```

AirPods本体のアドレスはどのPCでも同じで、PCごとに違う出力IDだけが自動で入れ替わります。そのPCでまだ一度もAirPodsの音を出していない場合、出力IDは最初の接続時に見つけて保存します。Bluetoothが付いていないデスクトップでは、USBのBluetoothアダプターが必要です。

## 自動起動

このPCではStartupのショートカットが既にこのフォルダーを参照しています。フォルダーを移動した場合は、その場所で`Install.ps1 -Start`を実行します。

リンクにホットキーは設定せず、常駐AHKがキーを受け取ります。解除は`Install.ps1 -RemoveStartup`。常駐終了はトレイの「終了」です。

## 設定と不調時の確認

`config.ini`の`Address`と`EndpointId`が対象機器で、通常は自動で入ります。AirPodsを複数ペアリングしている場合は、`Name`と同じ名前のもの、なければ最後に使ったものを選びます。再ペアリング後はトレイの「AirPodsを再検出」、またはPowerShellで：

```powershell
& 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe' .\AirPodsFastConnect.ahk --setup
```

通常は`Diagnostic=0`。成功時のログ書き込みを省き、失敗は`logs/errors.log`へ保存します。詳細な時刻が必要な場合だけ`Diagnostic=1`へ変更して常駐版を終了・起動し直してください。`logs/diagnostic.log`に受付からの相対時間を記録します。ログは上限512KiBで一世代だけ退避し、無制限に増やしません。

設定の読み取り専用検査（接続・出力・config.iniを変更しません）：

```powershell
& 'C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe' .\AirPodsFastConnect.ahk --check
```

`PollMs=100`はBluetooth状態と音声通知の補助確認、`OutputPollMs=25`は既定出力の確認、`TimeoutMs=12000`は接続待ちの期限、`RetryMs=5000`は接続要求を一度だけ再送するまでの時間です。通常は変更不要です。

## 構成

常駐AHKは1プロセス。音声状態通知は同梱の20KBのDLLを同じプロセスへ読み込みます。DLLが利用不能または32bit AHKの場合はタイマーで確認します。待機時は定期ポーリングしません。

`tools\SoundVolumeView.exe`（NirSoft、任意）は既定出力の内蔵切り替えが失敗した場合の予備です。無くても動きます。使う場合は[NirSoftの配布ページ](https://www.nirsoft.net/utils/sound_volume_view.html)から64bit版を入手し、`tools`フォルダーに置いてください。ライセンス上、GitHubには含めていません。

`tests\Connector-tests.ahk`は実機に触れないモックテストです（`AutoHotkey64.exe /ErrorStdOut tests\Connector-tests.ahk`）。既存コードのライセンスは`LICENSE-original.txt`を参照してください。
