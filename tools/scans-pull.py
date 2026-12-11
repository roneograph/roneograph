"""Usage: python3 scans-pull.py <bundle identifier> <destination> [device UDID]

Copies the scans (photos, flattened pages, previews, scan.json) from the app on the iPhone, the ones kept after leaving
the app too, one folder per scan, to tune detection and cleanup on real pages. Scans already in the destination only get
their scan.json again. Needs pymobiledevice3 and a development build of the app; the iPhone can be on the same Wi-Fi.
"""

import asyncio
import inspect
import os
import shutil
import sys

from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.house_arrest import HouseArrestService

FOLDERS = ("Library/Application Support/Scans", "Library/Application Support/Kept Scans")


async def resolve(value):
    return await value if inspect.isawaitable(value) else value


async def pull(bundle, destination, udid):
    try:
        lockdown = await resolve(create_using_usbmux(serial=udid))
        container = await resolve(HouseArrestService.create(lockdown, bundle))
    except Exception as error:
        sys.exit(f"Cannot reach the app on the iPhone ({error}): unlock it and keep it on the same Wi-Fi, or plug it in.")
    os.makedirs(destination, exist_ok=True)
    new = refreshed = 0
    for folder in FOLDERS:
        try:
            scans = [name for name in await resolve(container.listdir(folder)) if name not in (".", "..")]
        except Exception:
            continue
        for scan in scans:
            target = os.path.join(destination, scan)
            if os.path.isdir(target):
                try:
                    data = await resolve(container.get_file_contents(f"{folder}/{scan}/scan.json"))
                except Exception:
                    continue
                with open(os.path.join(target, "scan.json"), "wb") as file:
                    file.write(data)
                refreshed += 1
            else:
                partial = os.path.join(destination, ".partial")
                shutil.rmtree(partial, ignore_errors=True)
                os.makedirs(partial)
                await resolve(container.pull(f"{folder}/{scan}", partial, progress_bar=False))
                os.rename(os.path.join(partial, scan), target)
                os.rmdir(partial)
                new += 1
    await resolve(container.close())
    await resolve(lockdown.close())
    print(f"Copied {new} new scans to {destination}, refreshed {refreshed}.")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__.strip().splitlines()[0])
    asyncio.run(pull(sys.argv[1], sys.argv[2], sys.argv[3] if len(sys.argv) > 3 and sys.argv[3] else None))
