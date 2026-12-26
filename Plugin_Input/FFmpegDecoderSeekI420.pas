unit FFmpegDecoderSeekI420;

// 指定位置へseekし、映像フレームをI420バッファへ直接変換する。
// planar YUV420出力のseek decodeをデコーダ本体から分離する。

interface

uses
  FFmpegDecoderContext;

function DecodeFrameToI420(
  Context: TFFmpegDecoderContext;
  PositionMs: Double;
  Buffer: Pointer;
  BufferStride: Integer;
  out ErrorMessage: string
): Boolean;

implementation

uses
  System.Diagnostics, System.SysUtils, Winapi.Windows,
  FFmpegApi, FFmpegDecodeStats, FFmpegFrameConvert, FFmpegQsvDecode,
  FFmpegStreamInfo;

const
{$IFDEF DEBUG}
  DECODE_TRACE_ENABLED = True;  // Debug時だけデコードログを出す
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

  Line := FormatDateTime('yyyy-mm-dd hh:nn:ss.zzz', Now) + ' [FFmpegDecoder] ' + Msg;
  OutputDebugString(PChar(Line));
  LogFileName := IncludeTrailingPathDelimiter(GetEnvironmentVariable('TEMP')) + 'VW_Media_Input_decode.log';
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

function DecodeFrameToI420(
  Context: TFFmpegDecoderContext;
  PositionMs: Double;
  Buffer: Pointer;
  BufferStride: Integer;
  out ErrorMessage: string
): Boolean;
var
  FormatContext: PAVFormatContext;
  CodecContext: PAVCodecContext;
  Packet: PAVPacket;
  Frame: PAVFrame;
  Stream: PAVStream;
  Ret: Integer;
  TargetTs: Int64;
  MaxPostSeekPacketTs: Int64;
  QsvTimestampTolerance: Int64;
  DiscardedQsvFrameCount: Integer;
{$IFDEF DEBUG}
  Stopwatch: TStopwatch;
  TotalStopwatch: TStopwatch;
  ReadPacketCount: Integer;
  VideoPacketCount: Integer;
  DecodedFrameCount: Integer;
{$ENDIF}
begin
  ErrorMessage := '';
  Result := False;

  if Context = nil then
  begin
    ErrorMessage := 'Decoder context is nil.';
    Exit;
  end;

  FormatContext := PAVFormatContext(Context.FormatContext);
  CodecContext := PAVCodecContext(Context.CodecContext);
  Packet := PAVPacket(Context.Packet);
  Frame := PAVFrame(Context.Frame);
  Stream := PAVStream(Context.Stream);

  if (FormatContext = nil) or (CodecContext = nil) or (Packet = nil) or (Frame = nil) or (Stream = nil) then
  begin
    ErrorMessage := 'Decoder is not open.';
    Exit;
  end;

  try
{$IFDEF DEBUG}
    if DECODE_TRACE_ENABLED then
    begin
      ReadPacketCount := 0;
      VideoPacketCount := 0;
      DecodedFrameCount := 0;
    end;
{$ENDIF}
{$IFDEF DEBUG}
    if DECODE_TRACE_ENABLED then
      TotalStopwatch := TStopwatch.StartNew;
{$ENDIF}
    TargetTs := StreamTimestampFromMs(Stream, PositionMs);
    MaxPostSeekPacketTs := AV_NOPTS_VALUE;
    QsvTimestampTolerance := QsvSeekTimestampTolerance(Stream);
    DiscardedQsvFrameCount := 0;
    Ret := SeekVideoTimestamp(FormatContext, Stream, TargetTs);
    if Ret < 0 then
    begin
      ErrorMessage := TFFmpegApi.ErrorText(Ret);
      Exit;
    end;
    if not FlushVideoDecoderForSeek(CodecContext, Frame,
      Context.VideoUsesQsv and Context.VideoDecodeStarted, ErrorMessage) then
      Exit;
    Context.VideoDecodeStarted := False;
    if Context.AudioCodecContext <> nil then
      TFFmpegApi.avcodec_flush_buffers(PAVCodecContext(Context.AudioCodecContext));

    while TFFmpegApi.av_read_frame(FormatContext, Packet) >= 0 do
    begin
{$IFDEF DEBUG}
      if DECODE_TRACE_ENABLED then
        Inc(ReadPacketCount);
{$ENDIF}
      try
        if Packet.stream_index = Context.StreamIndex then
        begin
{$IFDEF DEBUG}
          if DECODE_TRACE_ENABLED then
            Inc(VideoPacketCount);
{$ENDIF}
        end;

        if Packet.stream_index <> Context.StreamIndex then
          Continue;

        UpdateQsvSeekPacketTimestamp(Packet, MaxPostSeekPacketTs);

{$IFDEF DEBUG}
        if DECODE_TRACE_ENABLED then
          Stopwatch := TStopwatch.StartNew;
{$ENDIF}
        Ret := TFFmpegApi.avcodec_send_packet(CodecContext, Packet);
        if Ret < 0 then
          Continue;
        Context.VideoDecodeStarted := True;

        while TFFmpegApi.avcodec_receive_frame(CodecContext, Frame) = 0 do
        begin
{$IFDEF DEBUG}
          if DECODE_TRACE_ENABLED then
            Inc(DecodedFrameCount);
{$ENDIF}
          if IsStaleQsvSeekFrame(Context.VideoUsesQsv, Frame.pts,
            MaxPostSeekPacketTs, QsvTimestampTolerance) then
          begin
            Inc(DiscardedQsvFrameCount);
{$IFDEF DEBUG}
            if DECODE_TRACE_ENABLED then
              DecodeTrace(Format(
                'qsv_seek_stale_discard file="%s" frame_pts=%d target_ts=%d ' +
                'max_packet_ts=%d tolerance_ts=%d discarded=%d',
                [Context.FileName, Frame.pts, TargetTs, MaxPostSeekPacketTs,
                 QsvTimestampTolerance, DiscardedQsvFrameCount]));
{$ENDIF}
            Continue;
          end;
          if (Frame.pts = AV_NOPTS_VALUE) or (Frame.pts >= TargetTs) then
          begin
            CopyFrameToI420Buffer(Frame, Buffer, BufferStride,
              Context.DirectSwsContext, Context.DirectSwsSrcWidth, Context.DirectSwsSrcHeight,
              Context.DirectSwsSrcFormat, Context.DirectSwsDstFormat);
{$IFDEF DEBUG}
            if DECODE_TRACE_ENABLED then
            begin
              Stopwatch.Stop;
              TotalStopwatch.Stop;
              FFmpegDecodeStats.UpdateVideoLoadStats(Context.DecodeStats, Stopwatch.Elapsed.TotalMilliseconds);
            end;
{$ENDIF}
{$IFDEF DEBUG}
            if DECODE_TRACE_ENABLED then
              DecodeTrace(Format(
                'seek_decode_i420 file="%s" pos_ms=%.3f target_ts=%d ' +
                'frame_pts=%d read_packets=%d video_packets=%d ' +
                'decoded_frames=%d src_fmt=%d dst_fmt=%d elapsed_ms=%.3f ' +
                'convert_ms=%.3f',
                [Context.FileName, PositionMs, TargetTs, Frame.pts,
                 ReadPacketCount, VideoPacketCount, DecodedFrameCount,
                 Context.DirectSwsSrcFormat, Context.DirectSwsDstFormat,
                 TotalStopwatch.Elapsed.TotalMilliseconds, Stopwatch.Elapsed.TotalMilliseconds]));
{$ENDIF}
            Result := True;
            Exit;
          end;
        end;
      finally
        TFFmpegApi.av_packet_unref(Packet);
      end;
    end;

{$IFDEF DEBUG}
    if DECODE_TRACE_ENABLED then
      TotalStopwatch.Stop;
{$ENDIF}
{$IFDEF DEBUG}
    if DECODE_TRACE_ENABLED then
      DecodeTrace(Format(
        'seek_decode_i420_failed file="%s" pos_ms=%.3f target_ts=%d ' +
        'read_packets=%d video_packets=%d decoded_frames=%d elapsed_ms=%.3f',
        [Context.FileName, PositionMs, TargetTs, ReadPacketCount, VideoPacketCount, DecodedFrameCount,
         TotalStopwatch.Elapsed.TotalMilliseconds]));
{$ENDIF}
    ErrorMessage := 'Frame could not be decoded.';
  except
    on E: Exception do
      ErrorMessage := E.ClassName + ': ' + E.Message;
  end;
end;

end.
