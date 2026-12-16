unit PluginAudioInputReader;

// AviUtl2入力プラグインの音声読み取り処理を担当するユニット。
// FFmpegデコーダからPCM16 stereo 48kHzを順次読み込み、func_read_audioの要求範囲へ返す。

interface

uses
  Winapi.Windows, System.SysUtils, System.Math, AviUtl2InputTypes,
  FFmpegDecoderTypes, FFmpegDecoder;

type
  // AviUtl2の音声読み取り要求に合わせてPCMキャッシュを管理するクラス。
  TPluginAudioInputReader = class
  private
    FDecoder        : TFFmpegDecoder; // 音声読み取り専用に開くFFmpegデコーダ
    FFileName       : string;          // ログで識別する入力ファイル名
    FFormat         : WAVEFORMATEX;    // AviUtl2へ返すPCM形式
    FPcm            : TBytes;          // デコード済みPCMキャッシュ
    FSampleCount    : Integer;         // 音声全体の想定サンプル数
    FStartOffset    : Integer;         // 映像先頭に対する音声先頭のサンプル位置
    FDecodedSamples : Integer;         // PCMキャッシュへデコード済みのサンプル数
    FDecodeFinished : Boolean;         // FFmpeg側の音声読み取りが終端に達したか
    FLastError      : string;          // 直近の音声読み取りエラー

    // WAVEFORMATEXのポインタをAviUtl2用に返す。
    function GetFormatPtr : PWAVEFORMATEX;
    // 音声入力として扱えるサンプル数を持っているかを返す。
    function GetHasAudio  : Boolean;
  public
    // 音声読み取り用デコーダとPCMキャッシュを解放する。
    destructor Destroy; override;
    // 指定ファイルの音声ストリームを読み取り可能な状態で開く。
    function Open(const FileName: string; const VideoInfo: TVideoInfo;
      out ErrorMessage: string): Boolean;
    // 指定範囲のPCMサンプルをAviUtl2のバッファへコピーする。
    function ReadAudio(Start, SampleLength: Integer; Buffer: Pointer): Integer;
    property Format: WAVEFORMATEX read FFormat;
    property FormatPtr: PWAVEFORMATEX read GetFormatPtr;
    property HasAudio: Boolean read GetHasAudio;
    property SampleCount: Integer read FSampleCount;
    property LastError: string read FLastError;
  end;

implementation

uses
  System.Diagnostics;

const
{$IFDEF DEBUG}
  DECODE_TRACE_ENABLED = True;  // Debug時だけ音声読み取り負荷をログへ出す
  AUDIO_SLOW_MS        = 16.0;  // 音声読み取りを遅いとみなすしきい値
{$ELSE}
  DECODE_TRACE_ENABLED = False; // Releaseではログ文字列生成を避ける
{$ENDIF}

// Debug時のデコードログをTEMPへ追記する。
procedure DecodeTrace(const Msg: string);
var
  F: TextFile;
  LogFileName: string;
  Line: string;
begin
  if not DECODE_TRACE_ENABLED then
    Exit;

  Line := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [PluginAudioInputReader] ' + Msg;
  OutputDebugString(PChar(Line));
  LogFileName := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) +
    'VW_Media_Input_decode.log';
  AssignFile(F, LogFileName);
  try
    if FileExists(LogFileName) then
      Append(F)
    else
      Rewrite(F);
    Writeln(F, Line);
  finally
    CloseFile(F);
  end;
end;

// WAVEFORMATEXのポインタをAviUtl2用に返す。
function TPluginAudioInputReader.GetFormatPtr: PWAVEFORMATEX;
begin
  Result := @FFormat;
end;

// 音声入力として扱えるサンプル数を持っているかを返す。
function TPluginAudioInputReader.GetHasAudio: Boolean;
begin
  Result := FSampleCount > 0;
end;

// 音声読み取り用デコーダとPCMキャッシュを解放する。
destructor TPluginAudioInputReader.Destroy;
begin
  FDecoder.Free;
  FPcm := nil;
  inherited Destroy;
end;

// 指定ファイルの音声ストリームを読み取り可能な状態で開く。
function TPluginAudioInputReader.Open(const FileName: string;
  const VideoInfo: TVideoInfo; out ErrorMessage: string): Boolean;
var
  AudioInfo        : TVideoInfo; // 音声読み取り用デコーダで取得した動画情報
  AudioDurationSec : Double;     // サンプル数計算に使う音声長
  SourceSamples    : Int64;      // 開始位置を補正する前の音声サンプル数
begin
  Result := False;
  ErrorMessage := '';
  FLastError := '';
  FFileName := FileName;

  if (not VideoInfo.Audio.Present) or (VideoInfo.Audio.OpenError <> '') then
  begin
    ErrorMessage := VideoInfo.Audio.OpenError;
    FLastError := ErrorMessage;
    Exit;
  end;

  FDecoder := TFFmpegDecoder.Create;
  if not FDecoder.OpenAudioOnly(FileName, AudioInfo, ErrorMessage) then
  begin
    FLastError := ErrorMessage;
    FreeAndNil(FDecoder);
    Exit;
  end;

  FFormat.wFormatTag := 1;
  FFormat.nChannels := 2;
  FFormat.nSamplesPerSec := 48000;
  FFormat.wBitsPerSample := 16;
  FFormat.nBlockAlign := FFormat.nChannels * FFormat.wBitsPerSample div 8;
  FFormat.nAvgBytesPerSec := FFormat.nSamplesPerSec * FFormat.nBlockAlign;
  FFormat.cbSize := 0;

  AudioDurationSec := VideoInfo.Audio.DurationSec;
  if AudioDurationSec <= 0 then
    AudioDurationSec := VideoInfo.DurationSec;
  FStartOffset := Round(EnsureRange(VideoInfo.Audio.StartOffsetSec * FFormat.nSamplesPerSec,
    Double(-High(Integer)), Double(High(Integer))));
  if AudioDurationSec > 0 then
  begin
    SourceSamples := Ceil(Min(AudioDurationSec * FFormat.nSamplesPerSec, Double(High(Integer))));
    FSampleCount := EnsureRange(SourceSamples + FStartOffset, Int64(0), Int64(High(Integer)));
  end;

  Result := FSampleCount > 0;
end;

// 指定範囲のPCMサンプルをAviUtl2のバッファへコピーする。
function TPluginAudioInputReader.ReadAudio(Start, SampleLength: Integer; Buffer: Pointer): Integer;
var
  AvailableSamples : Integer;   // 要求開始位置から残っているサンプル数
  SamplesToCopy    : Integer;   // 実際にコピーするサンプル数
  SilentSamples    : Integer;   // 音声開始より前の要求範囲を埋めるサンプル数
  SourceStart      : Integer;   // PCMキャッシュ内の読み取り開始サンプル
  TargetSamples    : Integer;   // PCMキャッシュへデコードするサンプル数
  SourceOffset     : NativeInt; // PCMキャッシュ内のコピー開始バイト位置
  BytesToCopy      : NativeInt; // 実際にコピーするバイト数
{$IFDEF DEBUG}
  Stopwatch        : TStopwatch; // 音声要求全体の所要時間
  RequestedStart   : Integer;    // AviUtl2から渡された元の開始サンプル位置
  DecodedBefore    : Integer;    // 要求処理前のデコード済みサンプル数
  ElapsedMs        : Double;     // 音声要求全体の所要時間
  NeededDecode     : Boolean;    // PCMキャッシュ追加デコードが必要だったか
{$ENDIF}
begin
  Result := 0;
  if (Buffer = nil) or (SampleLength <= 0) or (FDecoder = nil) or (FSampleCount <= 0) then
    Exit;

{$IFDEF DEBUG}
  RequestedStart := Start;
  DecodedBefore := FDecodedSamples;
  if DECODE_TRACE_ENABLED then
    Stopwatch := TStopwatch.StartNew;
{$ENDIF}

  if Start < 0 then
    Start := 0;
  if Start >= FSampleCount then
    Exit;

  AvailableSamples := FSampleCount - Start;
  SamplesToCopy := Min(SampleLength, AvailableSamples);
  SilentSamples := 0;
  if FStartOffset > Start then
    SilentSamples := Min(SamplesToCopy, FStartOffset - Start);

  FillChar(Buffer^, NativeInt(SampleLength) * FFormat.nBlockAlign, 0);
  if SilentSamples = SamplesToCopy then
    Exit(SilentSamples);

  Dec(SamplesToCopy, SilentSamples);
  SourceStart := Start + SilentSamples - FStartOffset;
  TargetSamples := SourceStart + SamplesToCopy;
{$IFDEF DEBUG}
  NeededDecode := (not FDecodeFinished) and (FDecodedSamples < TargetSamples);
{$ENDIF}
  if (not FDecodeFinished) and (FDecodedSamples < TargetSamples) then
  begin
    if not FDecoder.DecodeAudioPcm16Stereo48kUntil(TargetSamples, FPcm,
      FDecodedSamples, FDecodeFinished, FLastError) then
    begin
{$IFDEF DEBUG}
      if DECODE_TRACE_ENABLED then
      begin
        Stopwatch.Stop;
        DecodeTrace(System.SysUtils.Format(
          'read_audio_failed file="%s" start=%d length=%d decoded_before=%d ' +
          'decoded_after=%d pcm_bytes=%d elapsed_ms=%.3f err="%s"',
          [FFileName, RequestedStart, SampleLength, DecodedBefore, FDecodedSamples,
           Length(FPcm), Stopwatch.Elapsed.TotalMilliseconds, FLastError]));
      end;
{$ENDIF}
      Exit;
    end;
    if FDecodeFinished and (Int64(FDecodedSamples) + FStartOffset < FSampleCount) then
      FSampleCount := Max(Int64(0), Int64(FDecodedSamples) + FStartOffset);
  end;

  if SourceStart >= FDecodedSamples then
    Exit(SilentSamples);

  SamplesToCopy := Min(SamplesToCopy, FDecodedSamples - SourceStart);
  SourceOffset := NativeInt(SourceStart) * FFormat.nBlockAlign;
  BytesToCopy := NativeInt(SamplesToCopy) * FFormat.nBlockAlign;
  if BytesToCopy > 0 then
    Move(FPcm[SourceOffset], PByte(NativeUInt(Buffer) +
      NativeUInt(SilentSamples) * FFormat.nBlockAlign)^, BytesToCopy);

  Result := SamplesToCopy + SilentSamples;
{$IFDEF DEBUG}
  if DECODE_TRACE_ENABLED then
  begin
    Stopwatch.Stop;
    ElapsedMs := Stopwatch.Elapsed.TotalMilliseconds;
    DecodeTrace(System.SysUtils.Format(
      'read_audio file="%s" start=%d length=%d result=%d cache_hit=%s ' +
      'decoded_before=%d decoded_after=%d decoded_added=%d pcm_bytes=%d ' +
      'finished=%s elapsed_ms=%.3f slow=%s',
      [FFileName, RequestedStart, SampleLength, Result,
       BoolToStr(not NeededDecode, True), DecodedBefore,
       FDecodedSamples, FDecodedSamples - DecodedBefore, Length(FPcm),
       BoolToStr(FDecodeFinished, True), ElapsedMs,
       BoolToStr(ElapsedMs >= AUDIO_SLOW_MS, True)]));
  end;
{$ENDIF}
end;

end.
