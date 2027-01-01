#include <windows.h>
#include <wchar.h>
static wchar_t path[32768],cmd[32768];
int WINAPI wWinMain(HINSTANCE h,HINSTANCE prev,PWSTR args,int show){
 if(!GetModuleFileNameW(NULL,path,32768) || wcslen(path)>32000) return 1;
 wchar_t *base=wcsrchr(path,L'\\')+1;
 wcscpy_s(base,256,L"Datos");
 if((!CreateDirectoryW(path,NULL)&&GetLastError()!=ERROR_ALREADY_EXISTS)||!SetEnvironmentVariableW(L"APPDATA",path)){
  MessageBoxW(NULL,L"No se pudo crear la carpeta Datos. Copia el juego a una carpeta con permiso de escritura.",L"Rally Inca",MB_ICONERROR);return 1;
 }
 wcscpy_s(base,256,L"RallyIncaGame.exe");
 if(swprintf_s(cmd,32768,L"\"%s\" %s",path,args)<0)return 1;
 STARTUPINFOW si={sizeof(si)}; PROCESS_INFORMATION pi={0};
 if(!CreateProcessW(path,cmd,NULL,NULL,FALSE,0,NULL,NULL,&si,&pi)){
  MessageBoxW(NULL,L"No se pudo iniciar RallyIncaGame.exe.",L"Rally Inca",MB_ICONERROR);return 1;
 }
 CloseHandle(pi.hThread);
 WaitForSingleObject(pi.hProcess,INFINITE);
 DWORD status=1;GetExitCodeProcess(pi.hProcess,&status);CloseHandle(pi.hProcess);return status;
}
