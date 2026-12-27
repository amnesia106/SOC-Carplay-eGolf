# EvSocFeed — live vehicle data bridge for the HMI

`installer/payload/EvSocFeed.jar` is a small prebuilt Java 1.2 (J9) shim for the
MU1367 HMI (`HMI H29.319.75`). It is loaded as `-Xbootclasspath/p:` from
`lsd.sh` and writes a live snapshot to `/dev/shmem/evsoc.live`:

```
soc=60
range_km=110
range_gain_km=0
full_range_km=-1
residual_value=-1.0
charge_state=-1
charge_level=-1
plug_state=-1
ts=492344
end=1
```

The values come from the stock HMI callbacks on `DSICarEco` / `DSICarHybrid`:

| DSI callback | Used for |
|---|---|
| `DSICarHybrid.updateHybridCharge(int soc, int)` | displayed traction battery SoC (%) |
| `DSICarEco.updateBCmECurrentRange(BCmECurrentRange, int)` | current electric range (0.1 km → km) |
| `DSICarEco.updateBCmECatalogueRange(int, int, int, int)` | catalogue/max range (optional) |
| `DSICarEco.updateRDResidualEnergy1(RangeDataResidualEnergy, int)` | residual energy (experimental) |
| `DSICarHybrid.updateBatteryControlChargeState / Plug` | charging/plug state (experimental) |

The helper source in `src/evsoc/feed/EvSocFeed.java` is the complete code of our
own bridge class. Because the stock MU1367 HMI class that receives the DSI
callbacks is proprietary, the prebuilt JAR is generated locally from the unit's
own firmware and is **not** rebuilt by this repository; it contains no firmware
dumps, keys or vehicle data, only the shim for the stock MU1367 HMI
`H29.319.75`.

`ts` is milliseconds since the J9 boot; the hook therefore only checks that the
heartbeat `ts` keeps changing (the feed rewrites the file every 2 s).
