/* SPDX-License-Identifier: GPL-3.0-or-later */
package evsoc.feed;

import java.io.File;
import java.io.FileOutputStream;

/**
 * Tiny live-data bridge for the MU1367 EV-status hook (Java 1.2 / J9 compatible).
 *
 * Called from the shadowed HMI class HsmTargetHybridMonitor with values that the
 * stock HMI receives from DSICarHybrid / DSICarEco. Writes a key=value snapshot
 * to /dev/shmem/evsoc.live (path can be overridden with the system property
 * evsoc.live.path for host tests). A daemon heartbeat thread refreshes the file
 * (and its ts field) every 2 s so the C hook can detect a dead feed even though
 * the J9 wall clock here only counts milliseconds since boot. Never throws into
 * the HMI.
 */
public final class EvSocFeed implements Runnable {
    private static String livePath = null;
    private static int soc = -1;
    private static int rangeKm = -1;
    private static int rangeGainKm = -1;
    private static int fullRangeKm = -1;
    private static float residualValue = -1.0f;
    private static int residualUnit = -1;
    private static int residualState = -1;
    private static int chargeState = -1;
    private static int chargeLevel = -1;
    private static int plugState = -1;
    private static boolean seen = false;
    private static boolean started = false;

    static {
        try {
            Thread t = new Thread(new EvSocFeed());
            t.setDaemon(true);
            t.start();
            started = true;
        } catch (Throwable t) {
            started = false;
        }
    }

    private EvSocFeed() {
    }

    public void run() {
        while (true) {
            try {
                Thread.sleep(2000L);
            } catch (Throwable t) {
            }
            try {
                heartbeat();
            } catch (Throwable t) {
            }
        }
    }

    private static String path() {
        if (livePath == null) {
            String p = "/dev/shmem/evsoc.live";
            try {
                String prop = System.getProperty("evsoc.live.path");
                if (prop != null && prop.length() > 0) p = prop;
            } catch (Throwable t) {
            }
            livePath = p;
        }
        return livePath;
    }

    /* DSICarEco range values are in 0.1 km (unit 0) or 0.1 miles (unit 1). */
    private static int toKm(int value, int unit) {
        if (value < 0 || value >= 65534) return -1;
        if (unit == 1) {
            return (int) (((long) value * 1609L + 5000L) / 10000L);
        }
        return (value + 5) / 10;
    }

    public static synchronized void noteSoc(int value) {
        try {
            if (value < 0 || value > 100) return;
            if (value == soc) return;
            soc = value;
            seen = true;
            write();
        } catch (Throwable t) {
        }
    }

    public static synchronized void noteCurrentRange(int valuePrimary, int gainPrimary, int unit) {
        try {
            int km = toKm(valuePrimary, unit);
            int gainKm = toKm(gainPrimary, unit);
            boolean changed = false;
            if (km >= 0 && km != rangeKm) { rangeKm = km; changed = true; }
            if (gainKm >= 0 && gainKm != rangeGainKm) { rangeGainKm = gainKm; changed = true; }
            if (changed) {
                seen = true;
                write();
            }
        } catch (Throwable t) {
        }
    }

    public static synchronized void noteCatalogueRange(int value) {
        try {
            int km = (value >= 0 && value < 65534) ? (value + 5) / 10 : -1;
            if (km <= 0 || km > 1999) return;
            if (km == fullRangeKm) return;
            fullRangeKm = km;
            seen = true;
            write();
        } catch (Throwable t) {
        }
    }

    public static synchronized void noteResidualEnergy(float value, int unit, int state) {
        try {
            if (value == residualValue && unit == residualUnit && state == residualState) return;
            residualValue = value;
            residualUnit = unit;
            residualState = state;
            seen = true;
            write();
        } catch (Throwable t) {
        }
    }

    public static synchronized void noteChargeState(int state, int level) {
        try {
            if (state == chargeState && level == chargeLevel) return;
            chargeState = state;
            chargeLevel = level;
            seen = true;
            write();
        } catch (Throwable t) {
        }
    }

    public static synchronized void notePlugState(int state) {
        try {
            if (state == plugState) return;
            plugState = state;
            seen = true;
            write();
        } catch (Throwable t) {
        }
    }

    private static synchronized void heartbeat() {
        if (seen) write();
    }

    private static void write() {
        FileOutputStream out = null;
        try {
            long now = System.currentTimeMillis();
            StringBuffer sb = new StringBuffer(256);
            sb.append("soc=").append(soc).append('\n');
            sb.append("range_km=").append(rangeKm).append('\n');
            sb.append("range_gain_km=").append(rangeGainKm).append('\n');
            sb.append("full_range_km=").append(fullRangeKm).append('\n');
            sb.append("residual_value=").append(Float.toString(residualValue)).append('\n');
            sb.append("residual_unit=").append(residualUnit).append('\n');
            sb.append("residual_state=").append(residualState).append('\n');
            sb.append("charge_state=").append(chargeState).append('\n');
            sb.append("charge_level=").append(chargeLevel).append('\n');
            sb.append("plug_state=").append(plugState).append('\n');
            sb.append("ts=").append(now).append('\n');
            sb.append("end=1\n");
            byte[] bytes = sb.toString().getBytes("ISO-8859-1");
            String p = path();
            File dst = new File(p);
            File tmp = new File(p + ".tmp");
            /* QNX /dev/shmem does not support renameTo reliably; write directly. */
            out = new FileOutputStream(dst);
            out.write(bytes);
            out.flush();
            out.close();
            out = null;
            if (tmp.exists()) tmp.delete();
        } catch (Throwable t) {
            if (out != null) {
                try { out.close(); } catch (Throwable t2) {}
            }
        }
    }
}
