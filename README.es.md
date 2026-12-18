# Brillo del Samsung CF39 / C27F390 en Windows 11

Este repositorio añade un control de **Brillo** para el monitor **Samsung CF39 / C27F390** en
**Configuración → Sistema → Pantalla** y en Configuración rápida de Windows 11. Windows no muestra
un deslizador de brillo para un monitor externo de escritorio; este proyecto combina un filtro de
brillo KMDF personalizado con un pequeño programa que aplica el nivel a la gamma RGB del Samsung.

> **Estado:** funciona, probado en un Samsung C27F390 con Windows 11 26H2 (build 26300).
> El driver está **firmado solo con un certificado de pruebas local**, así que instalarlo hoy
> requiere **Modo de prueba** (`testsigning`). Aparece la marca de agua «Modo de prueba» y algunos
> juegos con anti-cheat pueden no arrancar. Para usarlo en Windows normal, con Modo de prueba
> apagado, hace falta una firma de Microsoft; consulta [docs/ATTESTATION.md](docs/ATTESTATION.md)
> (en inglés).

## ¿Qué pantallas son compatibles?

### Compatible de fábrica (probado)

| Monitor | Detalles |
|---|---|
| **Samsung CF39 curvo de 27 pulgadas, modelo C27F390 / C27F39xF, por HDMI** | El INF de Windows lo llama `CF39_C27F39xF (HDMI)`. EDID: fabricante `SAM`, producto `0D32`; ID de hardware PnP **`MONITOR\SAM0D32`**. Es la única pantalla que acepta el instalador. Probado a 1920×1080 con Windows 11 Pro 26H2 x64 y gráficos AMD Radeon integrados. |

`installer\install.ps1` se detiene si no encuentra un monitor presente con `DISPLAY\SAM0D32\*`.
Para comprobar el ID de tu monitor:

```powershell
Get-PnpDevice -Class Monitor -PresentOnly |
  Select-Object FriendlyName, InstanceId
```

El ID de instancia debe empezar por `DISPLAY\SAM0D32\`.

### No compatibles de fábrica

- **Variantes VGA/D-Sub** (por ejemplo `SAM0D33`): no están en el INF de este paquete.
- **Otros monitores Samsung u otras marcas:** el código del driver y el relay podrían adaptarse,
  pero este repositorio solo está probado con el C27F390 (`SAM0D32`). Cambiar solo el nombre en
  el INF no es una configuración soportada.
- **Portátiles o equipos con pantalla interna:** `BrightnessControl = 3` convierte al Samsung en
  el objetivo de brillo del sistema; en un portátil competiría con la pantalla interna.
- **Windows 10, ARM64, varios monitores, HDR/color avanzado, Intel/NVIDIA:** no probado aquí. El
  relay aplica una transformación gamma y busca únicamente el adaptador activo cuyo monitor
  contiene `SAM0D32`.

Más detalles en [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md) (inglés).

## Cómo funciona

```
Configuración / Configuración rápida / API de brillo de Windows
                              |
                    Display Enhancement Service
                              |
                     root\wmi WmiMonitorBrightness
                              |
                          monitor.sys
                              |
                    SbppMonFilter.sys  (filtro KMDF inferior)
                              |  responde _BCL / _BQC / _BCM
                       \\.\SbppBridge
                              |
                      samsung-relay.exe
                              |  aplica la gamma RGB a \\.\DISPLAY1
                       Samsung C27F390
```

- **Driver (`SbppMonFilter.sys`)**: filtro inferior sobre `DISPLAY\SAM0D32`. Su INF pone
  `BrightnessControl = 3`, el valor documentado por Microsoft para designar un monitor conectado
  por conector externo como objetivo de brillo del sistema, controlado por ACPI. El filtro
  responde a `_BCL`, `_BQC`, `_BCM` y ofrece la interfaz ACPI esperada; entonces Windows publica
  `WmiMonitorBrightness` y muestra el deslizador de Configuración.
- **Relay (`samsung-relay.exe`)**: aplicación de bandeja que recibe los porcentajes del filtro,
  los aplica a la **rampa gamma** del monitor y devuelve el nivel real. Se inicia con Windows.
- **¿Por qué gamma?** El C27F390 probado no respondió a DDC/CI en este equipo
  (`GetMonitorBrightness`/consultas VCP devolvieron `ERROR_GRAPHICS_DDCCI_INVALID_MESSAGE_COMMAND`
  o `INVALID_MESSAGE_CHECKSUM`). Por eso el brillo se aplica a la señal RGB mediante GDI. Esto
  **cambia visiblemente el brillo, pero no reduce la luz de fondo física** ni el consumo del
  monitor. En 0 % se mantiene un mínimo visible del 3 % de luminancia para evitar una pantalla
  completamente negra.

## Requisitos

- Windows 11 x64 de escritorio (probado en build 26300 / 26H2; Windows 10 no probado).
- Un monitor compatible: Samsung C27F390 con ID de hardware `DISPLAY\SAM0D32\*`.
- Permisos de administrador para instalar.
- **Secure Boot desactivado** en el firmware para la versión firmada con certificado de pruebas.
  Si usas BitLocker, suspéndelo o ten a mano la clave de recuperación antes de reiniciar.
- PowerShell 5.1. Se incluye el relay precompilado y el driver/catálogo sin firmar; no necesitas
  compilador ni WDK para una instalación de pruebas normal. (El SDK/WDK solo hace falta si
  recompilas el relay, regeneras el catálogo del driver o preparas un envío a Microsoft).

## Instalación (versión de pruebas)

> Esto activa **Modo de prueba** en Windows, muestra la marca de agua «Modo de prueba» y reduce la
> aplicación de integridad del kernel. Desinstálalo con el script cuando termines, o consigue un
> paquete firmado por Microsoft para uso normal (ver [docs/ATTESTATION.md](docs/ATTESTATION.md)).

1. Clona o descarga este repositorio en el PC con el monitor Samsung.
2. Abre **PowerShell como Administrador** en la carpeta del repositorio.
3. Ejecuta:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\installer\install.ps1
   ```

   El script busca el monitor Samsung, crea un certificado de pruebas local para este PC, firma
   el driver y el catálogo, confía en ese certificado, activa `testsigning` para el próximo
   arranque y registra una tarea de inicio de sesión que terminará la instalación.
4. **Reinicia Windows** e inicia sesión con la misma cuenta. Una tarea oculta se ejecuta una sola
   vez (unos 30 segundos tras iniciar sesión): instala el driver, reinicia el servicio de brillo
   de Windows (Display Enhancement Service), instala y arranca el relay y hace una prueba completa
   de brillo.
5. Abre **Configuración → Sistema → Pantalla**. En **Brillo y color** debe aparecer **Brillo**.
   Mueve el deslizador y el panel Samsung debe atenuarse o iluminarse.

Logs de la instalación automática:

- `C:\ProgramData\SamsungBrightnessControl\logs\finish-install.log`
- `C:\ProgramData\SamsungBrightnessControl\logs\finish-install.result.txt`
- `%LOCALAPPDATA%\SamsungBrightnessControl\relay.log`

Una ejecución correcta termina con `RESULT=SUCCESS` y cuatro líneas `PASS` para las pruebas de
ida y vuelta a 80 %, 30 %, 0 % y 100 %.

Si la tarea de finalización falla, deja `testsigning` activo y revisa esos logs. Las causas
típicas son un ID de hardware distinto, Secure Boot impidiendo `testsigning` o una política que
bloquea tareas programadas.

## Uso

### Uso normal (interfaz de Windows)

- **Configuración → Sistema → Pantalla → Brillo y color → Brillo**: mueve el deslizador.
- **Configuración rápida (Win + A)** debe mostrar el control de brillo, porque Windows ya publica
  `WmiMonitorBrightness` para el Samsung.
- Un **icono de sol en la bandeja** indica que el relay está activo. Clic izquierdo abre un pequeño
  deslizador; clic derecho abre estado/opciones. El icono puede estar oculto bajo la flecha **^**
  de la barra de tareas.
- Cualquier programa que use el brillo de Windows (`WmiSetBrightness`, API heredadas, teclas de
  brillo configuradas con ellas) también cambia el Samsung.

El deslizador va de 0 a 100. `100 %` es la salida nativa del panel; `0 %` deja un mínimo visible
del 3 % de luminancia. El uso normal debe hacerse desde el deslizador de Windows, no con el
comando `set` de diagnóstico.

### Diagnóstico por línea de comandos

```powershell
$relay = "$env:LOCALAPPDATA\Programs\SamsungBrightnessControl\samsung-relay.exe"
& $relay status
& $relay get              # leer el porcentaje actual de gamma
& $relay set 70           # escritura directa de diagnóstico; Windows no se entera
& $relay set 100          # restaurar la salida nativa
& $relay stop --wait 10   # detener el relay de bandeja (restaura gamma al 100 %)
& $relay version
```

`set` es solo para diagnóstico; para el funcionamiento normal usa Configuración o WMI.

## Desinstalar

Ejecuta como Administrador y reinicia:

```powershell
powershell -ExecutionPolicy Bypass -File C:\ProgramData\SamsungBrightnessControl\uninstall.ps1
```

El script restaura la gamma al 100 %, detiene y elimina la tarea del relay, quita el paquete del
driver y su valor `BrightnessControl`, retira el certificado de pruebas de los almacenes del
equipo, elimina el ajuste de gamma extendida y pone `testsigning off`. La marca de agua «Modo de
prueba» desaparece tras reiniciar.

## Compilar desde el código

- `build-relay.ps1` compila `bin\samsung-relay.exe` desde `relay\relay.cpp` con las herramientas
  C++ de Visual Studio 2022. El `bin\samsung-relay.exe` incluido es la compilación probada.
- El código del driver está en `driver\`. Es un driver KMDF; compilarlo requiere Visual Studio 2022
  con el Windows Driver Kit (conjunto de herramientas `WindowsKernelModeDriver10.0`) o el
  Enterprise WDK. El binario de kernel sin firmar en `driver\package\SbppMonFilter.sys` es el
  binario base de cuya funcionalidad se probó en el C27F390; el instalador lo firma localmente con
  un certificado de pruebas por PC.
- El catálogo en `driver\package\SbppMonFilter.cat` está generado sobre el INF y el SYS sin firmar.
  Si editas el INF o reemplazas el SYS, regenera y firma el catálogo (por ejemplo con `Inf2Cat` del
  WDK), o usa `attestation\prepare-submission.ps1` para un envío a Microsoft.

## Sin Modo de prueba

Windows 11 x64 solo carga drivers de kernel nuevos firmados por Microsoft. El certificado de
pruebas local solo funciona con Test Signing activo. Para quitar el Modo de prueba manteniendo
este driver hay que usar un **certificado EV** y una cuenta del **Microsoft Windows Hardware
Developer Program**: se sube el CAB a *Attestation signing*, Microsoft devuelve el paquete firmado
y luego se instala con `attestation\install-microsoft-signed.ps1`, que también apaga `testsigning`
y elimina el certificado local. Todo el procedimiento, requisitos y advertencias están en
[docs/ATTESTATION.md](docs/ATTESTATION.md) (inglés). La atestación de Microsoft está pensada para
escenarios de prueba (no es Windows Certified ni se publica por Windows Update para clientes
retail); para distribución pública se requiere HLK/WHCP.

Este repositorio **no está firmado por Microsoft**. El instalador incluido activa Modo de prueba
mientras no se use un paquete firmado por Microsoft.

## Créditos y licencia

Adaptación para Samsung CF39/C27F390 de
[mthole/studio-display-brightness](https://github.com/mthole/studio-display-brightness) (MIT,
Copyright © 2026 Highstorm Labs LLC), inspirado a su vez por
[Studio Brightness++](https://github.com/LitteRabbit-37/Studio-Brightness-PlusPlus).
El INF, el relay gamma, los instaladores y la documentación de compatibilidad de este repositorio
fueron adaptados por [dyyys0ft](https://github.com/dyyys0ft). Ver [LICENSE](LICENSE) y
[NOTICE.md](NOTICE.md).

El driver se proporciona tal cual, sin garantía; los drivers de kernel y el Modo de prueba tienen
riesgo de seguridad. Instálalo solo en un PC que controles y en el que sepas cómo recuperar el
sistema (Modo seguro, Secure Boot, configuración de arranque).
