; Nach Installation und Update: Windows-Icon-Zwischenspeicher leeren, damit Desktop- und Startmenü-Verknüpfung
; sofort das Icon der neuen Haze.exe zeigen (SHCNE_ASSOCCHANGED, SHCNF_IDLIST).
!macro customInstall
  System::Call 'shell32::SHChangeNotify(i 0x08000000, i 0, p 0, p 0)'
!macroend
