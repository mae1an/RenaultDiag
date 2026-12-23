# RenaultDiag

An iPhone and Mac diagnostic app for my cars, built around a Bluetooth ELM327 adapter (vLinker MC+). It started with a Renault, and now also has profiles for a Peugeot and a BMW.

## Why I built it

I tried several apps to connect to my car's OBD2 port. None of them worked properly, and none of them let me clear the warning messages on the dashboard. So I built my own app. Now it does everything I wanted.

## What it does

- **Fault scan across the whole car.** It talks to each ECU directly (engine, ABS/ESP, airbag, body control, instrument cluster, power steering, parking brake…), not only the engine like generic OBD apps.
- **Clear fault codes, like a garage tool.** Per ECU or all at once. After clearing it re-reads the memory and tells you if a fault comes straight back, which means the problem is still there.
- **Safety checks.** It refuses to clear while the car is moving or the engine is running, warns about airbag and brake faults, and saves the fault list to a history before every clear.
- **Live data.** Engine speed, temperatures, boost, airflow, EGR, fuel and more, with graphs and CSV export. Exhaust and DPF sensors are shown when the car provides them, with a warning when a sensor stays at zero or does not move.
- **Power.** Estimates horsepower during an acceleration, with a power-by-rpm curve and a history of runs. It uses the engine torque when the car reports it, and otherwise the acceleration and the car's weight (power at the wheels).
- **Vehicle info.** VIN, check-engine light, emissions readiness monitors, freeze frame, pending and permanent codes.
- **Value finder.** A read-only tool that lists the manufacturer-specific values an ECU will give, then records which ones move, to find data that standard OBD does not expose.
- **Configuration backup (Mac).** Saves everything an ECU gives about its settings, and compares two backups byte by byte to show what a change made elsewhere did. It only reads.
- **Several cars.** Pick the car at launch: each one has its own ECU addresses, commands, fault history and weight.
- **Console.** Every exchange with the adapter, shareable as a log for debugging.
- **Demo mode.** A simulated car with fake faults, to try the app without an adapter.

### On the Mac

The Mac app shares the same diagnostic code, with a larger interface: gauges, one chart per measure with a shared pointer, a table of every value with its minimum and maximum, a scatter plot of any measure against another, and all faults in one table.

The app interface is in French.

## Cars

| Car | Status |
|---|---|
| Renault Grand Scénic III (2013, 2.0 dCi) | Scan and clear confirmed on the real car, with the iPhone app |
| Peugeot 308 SW (2009) | Simulated only. Body ECUs are on OBD pins 3 and 8, so an adapter cable (3 to 6, 8 to 14) is probably needed |
| BMW X3 M40i (2021) | Simulated only. ECU addresses are the usual BMW ones, not checked on this car |

Tested with a vGate vLinker MC+ and an iPhone 13 Pro. The Mac app has only been run against the simulated cars so far.

## Install

### iPhone (iOS 17 or later)

1. Open `ScenicDiag.xcodeproj` in Xcode (the project keeps its original internal name) and choose the `ScenicDiag` scheme.
2. In Signing & Capabilities, pick your own team, and change the bundle identifier if needed.
3. Plug in your iPhone, select it, and press Run.
4. On the iPhone: Settings > General > VPN & Device Management, trust your developer certificate.

With a free Apple account, the app expires after 7 days; press Run again to reinstall.

### Mac (macOS 14 or later)

Choose the `RenaultDiagMac` scheme, pick your team, and press Run.

### Connecting

Connect to the adapter from the Connexion page of the app. Do not pair it in the system Bluetooth settings. The adapter talks to one device at a time, so close the app on the other one first.

## Limitations

- Manufacturer fault names (such as the DFxxx codes shown by Renault's dealer tool CLIP) are not public, so the app shows the code and a generic description. BMW faults appear as six-character BMW codes.
- It reads and clears faults. It does not write any configuration, code ECUs, or force DPF regenerations.
- Clearing a fault does not repair anything. If the warning comes back, the fault is real: get it checked, especially for airbag, brakes or engine.

## Development

The diagnostic logic lives in a Swift package with its own tests, which run without a car or an adapter:

```bash
cd Packages/DiagCore && swift test
```

## Credits

- Renault ECU address table from the [pyren](https://github.com/emtee40/pyren-OBD2) project.
- ELM327 initialisation sequences studied from [DDT4All](https://github.com/cedricp/ddt4all).
- Peugeot ECU addresses and commands from [arduino-psa-diag](https://github.com/ludwig-v/arduino-psa-diag).
- BMW CAN addressing studied from [EdiabasLib](https://github.com/uholeschak/ediabaslib).

## Disclaimer

This is a personal, unofficial project. It is not affiliated with, endorsed by, or connected to Renault, Peugeot or BMW. These names are trademarks of their owners. Use it at your own risk: you are responsible for what you do with your car.

## License

[MIT](LICENSE)
