# The built speech.dll, asked by way of the same C calls as the app, to write
# down what Windows itself says. Needs a connection, for the language.
param([string]$Dll)
$ErrorActionPreference = 'Stop'
$dir = New-Item -ItemType Directory -Force (Join-Path ([IO.Path]::GetTempPath()) 'speech સાંભળ') # a name with letters that are not ASCII
$from = [regex]::Match((Get-Content -Raw lib/services/speech.dart), "_from = '([^']+)'").Groups[1].Value
foreach ($f in 'en.tzf', 'silero_vad.onnx') {
  Invoke-WebRequest "$from$f.gz" -OutFile "$dir\$f.gz"
  $in = [IO.Compression.GZipStream]::new([IO.File]::OpenRead("$dir\$f.gz"), [IO.Compression.CompressionMode]::Decompress)
  $out = [IO.File]::Create("$dir\$f"); $in.CopyTo($out); $out.Close(); $in.Close()
}
Add-Type -AssemblyName System.Speech
$voice = [System.Speech.Synthesis.SpeechSynthesizer]::new()
$voice.SetOutputToWaveFile("$dir\said.wav")
$voice.Speak('The meeting with the school is on Monday morning. Please bring the two books and the water bottle.')
$voice.Dispose()
$path = (Resolve-Path $Dll).Path.Replace('\', '\\')
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class Speech {
  [DllImport("$path")] static extern int speech_run(byte[] m, byte[] v, byte[] a, byte[] l, uint threads, out IntPtr text);
  [DllImport("$path")] static extern void speech_free(IntPtr text);
  static byte[] C(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }
  public static string Run(string m, string v, string a, string l) {
    IntPtr p; int code = speech_run(C(m), C(v), C(a), C(l), 4, out p);
    string s = code + " " + Marshal.PtrToStringUTF8(p); speech_free(p); return s;
  }
}
"@
$time = [Diagnostics.Stopwatch]::StartNew()
$said = [Speech]::Run("$dir\en.tzf", "$dir\silero_vad.onnx", "$dir\said.wav", 'en-US')
Write-Host "$said ($($time.Elapsed.TotalSeconds.ToString('0.0')) s)"
if ($said -notmatch '^0 .*school.*monday.*water') { Write-Host 'FAIL  not what was said'; exit 1 }
$no = [Speech]::Run("$dir\en.tzf", "$dir\silero_vad.onnx", "$dir\en.tzf", 'en-US')
Write-Host $no
if ($no -notmatch '^1 ') { Write-Host 'FAIL  a file that is no recording'; exit 1 }
