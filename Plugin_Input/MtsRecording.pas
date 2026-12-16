unit MtsRecording;

// AVCHDの連番ファイルを調べ、分割前と同じ順序で読める区間を特定する。

interface

// 指定ファイルから連続する録画を調べる。分割が確認できた場合は先頭を含む一覧を返す。
function FindMtsRecordingParts(const FileName: string): TArray<string>;

implementation

uses
  System.Classes, System.Generics.Collections, System.SysUtils;

const
  M2TS_PACKET_SIZE   = 192;               // 到着時刻とTSパケットを合わせたバイト数
  TS_HEADER_OFFSET   = 4;                 // M2TSパケット内のTSヘッダー位置
  BOUNDARY_PACKETS   = 4096;              // 境界の片側で確認するパケット数
  VIDEO_PID          = $1011;             // AVCHDの主映像PID
  AUDIO_PID          = $1100;             // AVCHDの主音声PID
  ARRIVAL_MASK       = $3FFFFFFF;         // 30bitの到着時刻を取り出すマスク
  PES_TIMESTAMP_MASK = Int64($1FFFFFFFF); // 33bitのPTSとDTSの折り返しマスク
  MAX_ARRIVAL_GAP    = 2700000;           // 隣接パケットの到着時刻に許容する差 0.1秒
  MAX_PES_GAP        = 90000;             // 境界近くのPTSまたはDTSに許容する差 1秒
  NO_TIMESTAMP       = -1;                // 境界で対応するPTSまたはDTSを取得できなかった

type
  TStreamBoundary = record
    Counter : Integer; // 境界に最も近いペイロード付きパケットの連続カウンター
    Pts     : Int64;   // 境界に最も近い表示時刻
    Dts     : Int64;   // 境界に最も近いデコード時刻
  end;

  TMtsBoundary = record
    Arrival : Int64;           // ファイル端のパケット到着時刻
    Video   : TStreamBoundary; // 主映像パケットの境界情報
    Audio   : TStreamBoundary; // 主音声パケットの境界情報
  end;

// PESヘッダーに分割格納された33bitの時刻を読む。
function ReadPesTimestamp(const Data: TBytes; Offset: Integer): Int64;
begin
  if ((Data[Offset] and Data[Offset + 2] and Data[Offset + 4]) and 1) = 0 then
    Exit(NO_TIMESTAMP);
  Result := (Int64(Data[Offset] and $0E) shl 29) or (Int64(Data[Offset + 1]) shl 22) or
    (Int64(Data[Offset + 2] and $FE) shl 14) or (Int64(Data[Offset + 3]) shl 7) or
    (Data[Offset + 4] shr 1);
end;

// ストリームの境界に最も近いカウンターと時刻を集める。
function ReadStreamPacket(const Data: TBytes; Header: Integer; var Boundary: TStreamBoundary): Boolean;
var
  PacketEnd    : Integer; // TSパケットの直後
  Control      : Byte;    // adaptation fieldとペイロードの有無
  Payload      : Integer; // ペイロードの開始位置
  HeaderLength : Integer; // PES可変ヘッダーのバイト数
  ClockFlags   : Byte;    // PESヘッダーが持つPTSとDTSの指定
begin
  Result := False;
  Control := Data[Header + 3] shr 4;
  if ((Data[Header + 1] and $80) <> 0) or (Control = 0) or (Control > 3) then
    Exit;
  PacketEnd := Header + M2TS_PACKET_SIZE - TS_HEADER_OFFSET;
  Payload := Header + 4;
  if (Control and 2) <> 0 then
  begin
    Inc(Payload, 1 + Data[Header + 4]);
    if (Payload > PacketEnd) or
       ((Data[Header + 4] > 0) and ((Data[Header + 5] and $80) <> 0)) then
      Exit;
  end;
  if (Control and 1) = 0 then
    Exit(True);
  if Payload >= PacketEnd then
    Exit;
  if Boundary.Counter < 0 then
    Boundary.Counter := Data[Header + 3] and $0F;

  Result := True;
  if ((Data[Header + 1] and $40) = 0) or (Payload + 14 > PacketEnd) then
    Exit;
  if (Data[Payload] <> 0) or (Data[Payload + 1] <> 0) or (Data[Payload + 2] <> 1) then
    Exit;
  HeaderLength := Data[Payload + 8];
  ClockFlags := Data[Payload + 7] and $C0;
  if (Boundary.Pts = NO_TIMESTAMP) and ((ClockFlags and $80) <> 0) and (HeaderLength >= 5) then
    Boundary.Pts := ReadPesTimestamp(Data, Payload + 9);
  if (Boundary.Dts = NO_TIMESTAMP) and (ClockFlags = $C0) and
     (HeaderLength >= 10) and (Payload + 19 <= PacketEnd) then
    Boundary.Dts := ReadPesTimestamp(Data, Payload + 14);
end;

// ファイルを全走査せず、先頭か末尾のパケットだけを調べる。
function ReadMtsBoundary(const FileName: string; AtEnd: Boolean; out Boundary: TMtsBoundary): Boolean;
var
  Stream       : TFileStream; // 境界を読み出してすぐに閉じるストリーム
  Data         : TBytes;      // 境界付近のM2TSパケット
  FileSize     : Int64;       // open時のファイル全体のバイト数
  ReadSize     : Integer;     // 境界だけを読むバイト数
  PacketOffset : Integer;     // 境界側から調べているパケット位置
  Step         : Integer;     // パケットを調べる方向とバイト数
  Header       : Integer;     // 現在のTSヘッダー位置
  Pid          : Integer;     // 現在のパケットのストリーム識別子
begin
  Result := False;
  Boundary.Video.Counter := -1;
  Boundary.Video.Pts := NO_TIMESTAMP;
  Boundary.Video.Dts := NO_TIMESTAMP;
  Boundary.Audio := Boundary.Video;
  try
    Stream := TFileStream.Create(FileName, fmOpenRead or fmShareDenyWrite);
    try
      FileSize := Stream.Size;
      if (FileSize < M2TS_PACKET_SIZE) or ((FileSize mod M2TS_PACKET_SIZE) <> 0) then
        Exit;
      ReadSize := BOUNDARY_PACKETS * M2TS_PACKET_SIZE;
      if FileSize < ReadSize then
        ReadSize := Integer(FileSize);
      SetLength(Data, ReadSize);
      if AtEnd then
        Stream.Position := FileSize - ReadSize;
      Stream.ReadBuffer(Data[0], ReadSize);
    finally
      Stream.Free;
    end;
  except
    on E: EStreamError do
      Exit;
  end;

  PacketOffset := 0;
  Step := M2TS_PACKET_SIZE;
  if AtEnd then
  begin
    PacketOffset := Length(Data) - M2TS_PACKET_SIZE;
    Step := -M2TS_PACKET_SIZE;
  end;
  Boundary.Arrival := (Int64(Data[PacketOffset] and $3F) shl 24) or
    (Int64(Data[PacketOffset + 1]) shl 16) or (Int64(Data[PacketOffset + 2]) shl 8) or
    Data[PacketOffset + 3];

  while (PacketOffset >= 0) and (PacketOffset < Length(Data)) do
  begin
    Header := PacketOffset + TS_HEADER_OFFSET;
    if Data[Header] <> $47 then
      Exit;
    Pid := ((Data[Header + 1] and $1F) shl 8) or Data[Header + 2];
    case Pid of
      VIDEO_PID:
        if not ReadStreamPacket(Data, Header, Boundary.Video) then
          Exit;
      AUDIO_PID:
        if not ReadStreamPacket(Data, Header, Boundary.Audio) then
          Exit;
    end;
    Inc(PacketOffset, Step);
  end;
  Result := (Boundary.Video.Counter >= 0) and (Boundary.Audio.Counter >= 0);
end;

// 時刻が折り返す場合も境界をまたぐ正方向の差を判定できるようにする。
function TimestampsFollow(Previous, Next, Mask, MaxGap: Int64): Boolean;
var
  Gap : Int64; // 折り返しを考慮した正方向の時刻差
begin
  Gap := (Next - Previous) and Mask;
  Result := (Previous <> NO_TIMESTAMP) and (Next <> NO_TIMESTAMP) and (Gap > 0) and (Gap <= MaxGap);
end;

// 到着時刻と映像・音声の連続カウンターおよび時刻が続く境界だけを採用する。
function BoundariesFollow(const Previous, Next: TMtsBoundary): Boolean;
begin
  Result := False;
  if not TimestampsFollow(Previous.Arrival, Next.Arrival, ARRIVAL_MASK, MAX_ARRIVAL_GAP) or
     (((Previous.Video.Counter + 1) and $0F) <> Next.Video.Counter) or
     (((Previous.Audio.Counter + 1) and $0F) <> Next.Audio.Counter) or
     not TimestampsFollow(Previous.Audio.Pts, Next.Audio.Pts, PES_TIMESTAMP_MASK, MAX_PES_GAP) then
    Exit;
  if (Previous.Video.Dts <> NO_TIMESTAMP) and (Next.Video.Dts <> NO_TIMESTAMP) then
    Result := TimestampsFollow(Previous.Video.Dts, Next.Video.Dts, PES_TIMESTAMP_MASK, MAX_PES_GAP)
  else
    Result := TimestampsFollow(Previous.Video.Pts, Next.Video.Pts, PES_TIMESTAMP_MASK, MAX_PES_GAP);
end;

// 同じフォルダで、拡張子と数字の桁数が一致する次のファイルを順に調べる。
function FindMtsRecordingParts(const FileName: string): TArray<string>;
var
  Parts         : TList<string>; // 確認できたファイルを録画順に並べた一覧
  CurrentFile   : string;        // 次候補との連続性を調べる現在のファイル
  NextFile      : string;        // 次の番号に対応する候補ファイル
  BaseName      : string;        // 拡張子を除いた先頭ファイル名
  Extension     : string;        // 元の拡張子
  Prefix        : string;        // フォルダと連番より前の文字列
  Digits        : string;        // 次の番号の10進数文字列
  DigitStart    : Integer;       // ファイル名末尾の数字が始まる位置
  DigitCount    : Integer;       // 元の連番の桁数
  Number        : Integer;       // 最後に確認した番号
  PreviousTail  : TMtsBoundary;  // 現在のファイルの末尾
  NextHead      : TMtsBoundary;  // 候補ファイルの先頭
begin
  Result := nil;
  Extension := ExtractFileExt(FileName);
  if not SameText(Extension, '.mts') then
    Exit;
  CurrentFile := ExpandFileName(FileName);
  BaseName := ChangeFileExt(ExtractFileName(CurrentFile), '');
  DigitStart := Length(BaseName);
  while (DigitStart > 0) and CharInSet(BaseName[DigitStart], ['0'..'9']) do
    Dec(DigitStart);
  DigitCount := Length(BaseName) - DigitStart;
  if (DigitCount = 0) or not TryStrToInt(Copy(BaseName, DigitStart + 1, DigitCount), Number) then
    Exit;
  Prefix := ExtractFilePath(CurrentFile) + Copy(BaseName, 1, DigitStart);

  Parts := TList<string>.Create;
  try
    while Number < High(Integer) do
    begin
      Inc(Number);
      Digits := IntToStr(Number);
      if Length(Digits) > DigitCount then
        Break;
      NextFile := Prefix + StringOfChar('0', DigitCount - Length(Digits)) + Digits + Extension;
      if not FileExists(NextFile) or not ReadMtsBoundary(CurrentFile, True, PreviousTail) or
         not ReadMtsBoundary(NextFile, False, NextHead) or not BoundariesFollow(PreviousTail, NextHead) then
        Break;
      if Parts.Count = 0 then
        Parts.Add(CurrentFile);
      Parts.Add(NextFile);
      CurrentFile := NextFile;
    end;
    Result := Parts.ToArray;
  finally
    Parts.Free;
  end;
end;

end.
