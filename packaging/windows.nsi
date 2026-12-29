; The installer for Windows, made by scripts/pack-windows.sh. For the current user, so it asks for no administrator.
;   makensis -DVERSION=0.2.0 -DAPP=<folder BambooPictures> -DLISTS=<folder with remove.nsh> -DICON=<ico> -DOUT=<exe> windows.nsi
; The library (stars, albums) is in %APPDATA% and stays there after an update and after the removal.
Unicode true
ManifestDPIAware true
SetCompressor /SOLID lzma
RequestExecutionLevel user
!include MUI2.nsh
!include FileFunc.nsh
!define NAME "Bamboo Pictures"
!define EXE bamboo-pictures.exe
!define UNINST "Software\Microsoft\Windows\CurrentVersion\Uninstall\BambooPictures"
!define OPEN "Software\Classes\Applications\${EXE}"
Name "${NAME}"
OutFile "${OUT}"
InstallDir "$LOCALAPPDATA\Programs\Bamboo Pictures"
InstallDirRegKey HKCU "${UNINST}" InstallLocation
VIProductVersion "${VERSION}.0"
VIAddVersionKey ProductName "${NAME}"
VIAddVersionKey FileDescription "${NAME} Setup"
VIAddVersionKey FileVersion "${VERSION}"
VIAddVersionKey LegalCopyright "David Urban, GPL-3.0-or-later"
!define MUI_ICON "${ICON}"
!define MUI_UNICON "${ICON}"
!define MUI_FINISHPAGE_RUN "$INSTDIR\${EXE}"
!insertmacro MUI_PAGE_DIRECTORY
!insertmacro MUI_PAGE_INSTFILES
!insertmacro MUI_PAGE_FINISH
!insertmacro MUI_UNPAGE_CONFIRM
!insertmacro MUI_UNPAGE_INSTFILES
!macro LANG id text
  !insertmacro MUI_LANGUAGE "${id}"
  LangString RUNNING ${LANG_${id}} "${text}"
!macroend
!insertmacro LANG English "Bamboo Pictures is running. Close it and click Retry."
!insertmacro LANG Czech "Aplikace Bamboo Pictures běží. Zavři ji a klikni na Opakovat."
!insertmacro LANG German "Bamboo Pictures läuft noch. Bitte schließen und auf Wiederholen klicken."
!insertmacro LANG French "Bamboo Pictures est ouvert. Fermez-le, puis cliquez sur Réessayer."
!insertmacro LANG Polish "Program Bamboo Pictures jest uruchomiony. Zamknij go i kliknij Ponów próbę."
!insertmacro LANG Spanish "Bamboo Pictures está abierto. Ciérrelo y haga clic en Reintentar."
!insertmacro LANG Italian "Bamboo Pictures è aperto. Chiudilo e fai clic su Riprova."

; A running program cannot be replaced. A silent run waits 20 s for its end, as in an update, and gives up with code 2.
!macro CLOSED un
Function ${un}Closed
  StrCpy $1 0
  again:
  IfFileExists "$INSTDIR\${EXE}" 0 done
  ClearErrors
  FileOpen $0 "$INSTDIR\${EXE}" a
  IfErrors 0 free
  IfSilent 0 ask
  IntOp $1 $1 + 1
  Sleep 500
  IntCmp $1 40 ask again
  ask:
  MessageBox MB_RETRYCANCEL|MB_ICONEXCLAMATION "$(RUNNING)" /SD IDCANCEL IDRETRY again
  SetErrorLevel 2
  Quit
  free:
  FileClose $0
  done:
FunctionEnd
!macroend
!insertmacro CLOSED ""
!insertmacro CLOSED "un."

Var Again
Section
  ; WinSparkle passes /RUN with /S: the updated program starts again.
  ${GetParameters} $0
  ClearErrors
  ${GetOptions} $0 "/RUN" $Again
  StrCpy $Again 1
  IfErrors 0 +2
  StrCpy $Again 0
  Call Closed
  ; The files of the version before go first: it knows which ones are its own.
  IfFileExists "$INSTDIR\uninstall.exe" 0 +2
  ExecWait '"$INSTDIR\uninstall.exe" /S _?=$INSTDIR'
  SetOutPath "$INSTDIR"
  File /r "${APP}\*.*"
  WriteUninstaller "$INSTDIR\uninstall.exe"
  CreateShortcut "$SMPROGRAMS\${NAME}.lnk" "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${UNINST}" DisplayName "${NAME}"
  WriteRegStr HKCU "${UNINST}" DisplayVersion "${VERSION}"
  WriteRegStr HKCU "${UNINST}" DisplayIcon "$INSTDIR\${EXE}"
  WriteRegStr HKCU "${UNINST}" Publisher "David Urban"
  WriteRegStr HKCU "${UNINST}" URLInfoAbout "https://red-panda.cz/bamboo-pictures/"
  WriteRegStr HKCU "${UNINST}" InstallLocation "$INSTDIR"
  WriteRegStr HKCU "${UNINST}" UninstallString '"$INSTDIR\uninstall.exe"'
  WriteRegStr HKCU "${UNINST}" QuietUninstallString '"$INSTDIR\uninstall.exe" /S'
  WriteRegDWORD HKCU "${UNINST}" NoModify 1
  WriteRegDWORD HKCU "${UNINST}" NoRepair 1
  ${GetSize} "$INSTDIR" "/S=0K" $0 $1 $2
  WriteRegDWORD HKCU "${UNINST}" EstimatedSize $0
  ; Offered under "Open with", without taking the pictures from another program.
  WriteRegStr HKCU "${OPEN}" FriendlyAppName "${NAME}"
  WriteRegStr HKCU "${OPEN}\shell\open\command" "" '"$INSTDIR\${EXE}" "%1"'
  !macro KIND ext
    WriteRegStr HKCU "${OPEN}\SupportedTypes" ".${ext}" ""
  !macroend
  !insertmacro KIND jpg
  !insertmacro KIND jpeg
  !insertmacro KIND png
  !insertmacro KIND heic
  !insertmacro KIND heif
  !insertmacro KIND avif
  !insertmacro KIND webp
  !insertmacro KIND tif
  !insertmacro KIND tiff
  !insertmacro KIND gif
  !insertmacro KIND bmp
  !insertmacro KIND jxl
  !insertmacro KIND dng
  !insertmacro KIND cr2
  !insertmacro KIND cr3
  !insertmacro KIND nef
  !insertmacro KIND arw
  !insertmacro KIND raf
  !insertmacro KIND orf
  !insertmacro KIND rw2
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
  StrCmp $Again 1 0 +2
  Exec '"$INSTDIR\${EXE}"'
SectionEnd

Section Uninstall
  Call un.Closed
  ; Only what the installer brought, file by file. A folder goes when nothing else is in it.
  !include "${LISTS}\remove.nsh"
  Delete "$INSTDIR\uninstall.exe"
  RMDir "$INSTDIR"
  Delete "$SMPROGRAMS\${NAME}.lnk"
  DeleteRegKey HKCU "${UNINST}"
  DeleteRegKey HKCU "${OPEN}"
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
SectionEnd
