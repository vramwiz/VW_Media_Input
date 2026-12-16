# 動画IN

動画IN は、AviUtl2 用の入力プラグインです。
FFmpeg 8.1 系 DLL を利用して、動画ファイルと音声ファイルを AviUtl2 へ読み込むことを目的にしています。

## 特徴

- FFmpeg ベースの動画/音声入力プラグイン
- AviUtl2 の入力プラグインとして動作
- 映像は通常 YUY2、アルファ付き素材は RGBA32 で AviUtl2 へ直接出力
- 音声は PCM16 stereo 48kHz として出力
- 余計な UI を持たない軽量構成

## 対応ファイル

現在のフィルター対象:

- `*.mp4`
- `*.mov`
- `*.mkv`
- `*.avi`
- `*.wmv`
- `*.asf`
- `*.webm`
- `*.mpg`
- `*.mpeg`
- `*.mts`
- `*.m2ts`
- `*.ts`
- `*.m4v`
- `*.mp3`
- `*.wav`
- `*.m4a`
- `*.aac`
- `*.wma`
- `*.flac`
- `*.ogg`
- `*.opus`

`*.wmv` / `*.asf` / `*.webm` / `*.mpg` / `*.mpeg` / `*.ts` / `*.m4v` は、FFmpeg に渡す仮対応として追加しています。
実ファイルでの確認は今後進めます。

`*.mp3` / `*.wav` / `*.m4a` / `*.aac` / `*.wma` / `*.flac` / `*.ogg` / `*.opus` は音声専用入力として扱います。
音声は FFmpeg 経由で PCM16 stereo 48kHz に変換して AviUtl2 へ返します。

### 分割されたAVCHD録画

拡張子が `.MTS` のまま、AviUtl2 にドラッグ＆ドロップできます。
同じフォルダに連番の `.MTS` があり、ファイルの境界で映像と音声のパケットが続いている場合は、1本の素材として読み込みます。
`0004.MTS` をドロップすると、`0004.MTS` を起点に、番号とパケットが連続する最後のファイルまでを開きます。
動画INは分割ファイルを直接読み込みます。
プロジェクトを開き直すときも、録画を構成するファイルを同じフォルダに置いてください。

## ダウンロード

最新版は GitHub Releases から取得してください。

- [最新版のリリース](https://github.com/vramwiz/VW_Media_Input/releases/latest)

## インストール

リリース zip `VW_Media_Input.zip` を展開し、含まれている `VW_Media_Input` フォルダを次の場所へ配置してください。

```text
C:\ProgramData\aviutl2\Plugin\VW_Media_Input
```

配置例:

```text
C:\ProgramData\aviutl2\Plugin
└─ VW_Media_Input
   ├─ VW_Media_Input.aui2
   ├─ avcodec-62.dll
   ├─ avformat-62.dll
   ├─ avutil-60.dll
   ├─ swresample-6.dll
   └─ swscale-9.dll
```

## ライセンス

このプロジェクトは GNU General Public License v3.0 で公開しています。

- [LICENSE](LICENSE)

リリース zip には FFmpeg の共有ライブラリを同梱しています。
同梱している FFmpeg は GPL v3 の `8.1.1-full_build-www.gyan.dev` です。
配布物に含まれる `THIRD_PARTY_NOTICES.txt`、`FFmpeg-LICENSE.txt`、`FFmpeg-README.txt` も確認してください。

