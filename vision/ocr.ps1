$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null=[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime]
$null=[Windows.Storage.Streams.IRandomAccessStream,Windows.Storage.Streams,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Graphics.Imaging.SoftwareBitmap,Windows.Graphics.Imaging,ContentType=WindowsRuntime]
$null=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]
$null=[Windows.Media.Ocr.OcrResult,Windows.Foundation,ContentType=WindowsRuntime]
$method=[System.WindowsRuntimeSystemExtensions].GetMethods()|Where-Object {$_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Count -eq 1 -and $_.GetGenericArguments().Count -eq 1}|Select-Object -First 1
function AwaitLocalResult($op,$type){$task=$method.MakeGenericMethod($type).Invoke($null,@($op));$task.GetAwaiter().GetResult()}
[Console]::OutputEncoding=[System.Text.UTF8Encoding]::new($false)
$path=$env:GB_VISION_IMAGE
$enhanced=Join-Path ([IO.Path]::GetTempPath()) ("gb-ocr-"+[guid]::NewGuid().ToString("N")+".png")
$errorsList=@()
function ReadWindowsText([string]$imagePath){
    $stream=$null
    $bmp=$null
    try{
        $f=AwaitLocalResult ([Windows.Storage.StorageFile]::GetFileFromPathAsync($imagePath)) ([Windows.Storage.StorageFile])
        $stream=AwaitLocalResult ($f.OpenAsync(0)) ([Windows.Storage.Streams.IRandomAccessStream])
        $dec=AwaitLocalResult ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $bmp=AwaitLocalResult ($dec.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        $res=AwaitLocalResult ($engine.RecognizeAsync($bmp)) ([Windows.Media.Ocr.OcrResult])
        return (($res.Lines | ForEach-Object {$_.Text}) -join "`n").Trim()
    }finally{
        if($bmp){$bmp.Dispose()}
        if($stream){$stream.Dispose()}
    }
}
function Digits([string]$text){
    return ([regex]::Matches($text,'[0-9]+(?:[.][0-9]+)?') | ForEach-Object {$_.Value}) -join '|'
}
$raw='';$aug='';$cn='';$engine=$null
try{
    $engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
    if(!$engine){
        $lang=[Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages|Select-Object -First 1
        if($lang){$engine=[Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage($lang)}
    }
    if(!$engine){$errorsList+='Windows OCR 语言不可用'}
    else{$raw=ReadWindowsText $path}
}catch{$errorsList+='Windows OCR 原图异常'}
try{
    $psi=New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName=if ($env:GB_OCR_PYTHON) { $env:GB_OCR_PYTHON } else { Join-Path $env:LOCALAPPDATA 'GeminiBridge\install\venv\Scripts\python.exe' }
    $psi.Arguments='-I -B -X utf8 "' + (Join-Path $env:LOCALAPPDATA 'GeminiBridge\vision\enhance.py') + '"'
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    $psi.RedirectStandardOutput=$true
    $psi.EnvironmentVariables['GB_OCR_OUT']=$enhanced
    $proc=[System.Diagnostics.Process]::Start($psi)
    $reader=$proc.StandardOutput.ReadToEndAsync()
    if(!$proc.WaitForExit(3800)){$proc.Kill();$proc.WaitForExit();throw 'helper timeout'}
    if($proc.ExitCode -ne 0){throw 'helper error'}
    $info=$reader.Result | ConvertFrom-Json
    if($info.status -eq 'ok'){$cn=[string]$info.cn}
    elseif($info.status -ne 'uniform'){$errorsList+='CnOCR 异常 '+$info.status}
    if($engine -and [IO.File]::Exists($enhanced)){$aug=ReadWindowsText $enhanced}
}catch{$errorsList+='增强识别未完成'}
finally{
    if($proc){$proc.Dispose()}
    if([IO.File]::Exists($enhanced)){[IO.File]::Delete($enhanced)}
}
$items=[ordered]@{'Windows 原图'=$raw;'Windows 增强'=$aug;'CnOCR 行识别'=$cn}

$groups=@()
$numbers=@()
foreach($key in $items.Keys){
    $value=$items[$key]
    if(!$value){continue}
    $norm=($value -replace '(?<=[^0-9])\s+|\s+(?=[^0-9])','').Trim()
    $prior=$groups|Where-Object {$_.norm -ceq $norm}|Select-Object -First 1
    if($prior){$prior.label+=' + '+$key;continue}
    $groups+=[pscustomobject]@{norm=$norm;label=$key;val=$value}
    $num=Digits $value
    if($num -and $numbers -notcontains $num){$numbers+=$num}
}
if($numbers.Count -gt 1){[Console]::WriteLine('[需复核] 不同识别结果的数字或覆盖范围不一致，请核对原始数据。')}
if($errorsList.Count){[Console]::WriteLine('[识别异常] '+($errorsList -join ' / '))}
if($groups.Count){
    $remaining=3110
    foreach($group in $groups){
        $limit=[int][Math]::Floor($remaining/$groups.Count)
        $part=$group.val
        if($part.Length -gt $limit){$part=$part.Substring(0,$limit)+'…[节选]'}
        [Console]::WriteLine('['+$group.label+'] '+$part)
    }
}elseif($errorsList.Count){throw 'OCR not available'}
