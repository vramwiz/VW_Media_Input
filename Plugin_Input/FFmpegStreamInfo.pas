unit FFmpegStreamInfo;

// FFmpegの入力コンテキストからストリーム情報を読み取る補助ユニット。
// デコーダ本体へ渡すTVideoInfoに音声ストリームの基本情報を反映する。

interface

uses
  FFmpegApi, FFmpegDecoderTypes;

// 入力ファイル内の音声ストリーム情報をTVideoInfoへ読み込む。
procedure ReadAudioInfo(FormatContext: PAVFormatContext; var Info: TVideoInfo);
// MPEG-TSの映像長と、映像の先頭を基準にした音声開始位置を反映する。
procedure ReadMpegTsTiming(FormatContext: PAVFormatContext; VideoStream: PAVStream; var Info: TVideoInfo);

implementation

// 入力ファイル内の音声ストリーム情報をTVideoInfoへ読み込む。
procedure ReadAudioInfo(FormatContext: PAVFormatContext; var Info: TVideoInfo);
var
  StreamIndex: Integer; // FFmpegが選んだ最適な音声ストリーム番号
  Stream: PAVStream; // 対象の音声ストリーム
  CodecPar: PAVCodecParameters; // 音声ストリームのコーデック情報
begin
  StreamIndex := TFFmpegApi.av_find_best_stream(FormatContext, AVMEDIA_TYPE_AUDIO, -1, -1, nil, 0);
  if StreamIndex < 0 then
    Exit;

  Stream := StreamAt(FormatContext, StreamIndex);
  if not Assigned(Stream) or not Assigned(Stream.codecpar) then
    Exit;

  CodecPar := Stream.codecpar;
  Info.Audio.Present := True;
  Info.Audio.StreamIndex := StreamIndex;
  Info.Audio.SampleRate := CodecPar.sample_rate;
  Info.Audio.Channels := CodecPar.ch_layout.nb_channels;
  Info.Audio.SampleFormat := CodecPar.format;
  Info.Audio.SampleFormatName := SampleFormatName(CodecPar.format);

  if (Stream.duration > 0) and (Stream.time_base.num > 0) and (Stream.time_base.den > 0) then
    Info.Audio.DurationSec := Stream.duration * Stream.time_base.num / Stream.time_base.den
  else
    Info.Audio.DurationSec := Info.DurationSec;
end;

// MPEG-TSの映像長と、映像の先頭を基準にした音声開始位置を反映する。
procedure ReadMpegTsTiming(FormatContext: PAVFormatContext; VideoStream: PAVStream; var Info: TVideoInfo);
var
  AudioStream   : PAVStream; // 音声開始時刻を取得するストリーム
  VideoTimeBase : Double;    // 映像PTSの1単位あたりの秒数
  AudioTimeBase : Double;    // 音声PTSの1単位あたりの秒数
begin
  if not IsMpegTs(FormatContext) then
    Exit;

  VideoTimeBase := RationalToDouble(VideoStream.time_base);
  if VideoTimeBase <= 0 then
    Exit;
  if VideoStream.duration > 0 then
    Info.DurationSec := VideoStream.duration * VideoTimeBase;

  if not Info.Audio.Present or (VideoStream.start_time = AV_NOPTS_VALUE) then
    Exit;
  AudioStream := StreamAt(FormatContext, Info.Audio.StreamIndex);
  if AudioStream = nil then
    Exit;
  AudioTimeBase := RationalToDouble(AudioStream.time_base);
  if (AudioTimeBase > 0) and (AudioStream.start_time <> AV_NOPTS_VALUE) then
    Info.Audio.StartOffsetSec := AudioStream.start_time * AudioTimeBase -
      VideoStream.start_time * VideoTimeBase;
end;

end.
