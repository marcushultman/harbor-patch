#!/usr/bin/env bash
# Patches the installed Harbor app from its shipped TypeScript source.
# Usage: ./patch-harbor-camera-layout.sh
set -euo pipefail

readonly APP_PATH="${HARBOR_APP_PATH:-/Applications/Harbor.app}"
readonly APP_ASAR="$APP_PATH/Contents/Resources/app.asar"
readonly ASAR_BIN=(npx --yes @electron/asar)
readonly BACKUP_PATH="$APP_ASAR.backup-$(date +%Y%m%d-%H%M%S)"

if [[ ! -f "$APP_ASAR" ]]; then
  echo "Harbor app archive not found: $APP_ASAR" >&2
  exit 1
fi

if [[ ! -w "$(dirname "$APP_ASAR")" ]]; then
  echo "The Harbor Resources directory is not writable. Run this script with sudo." >&2
  exit 1
fi

if pgrep -f "${APP_PATH//./\\.}" >/dev/null 2>&1; then
  echo "Quit Harbor before running this script." >&2
  exit 1
fi

readonly WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/harbor-camera-layout.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

echo "Extracting Harbor source..."
"${ASAR_BIN[@]}" extract "$APP_ASAR" "$WORK_DIR/app"
cd "$WORK_DIR/app"

echo "Applying camera-layout source patch..."
node <<'NODE'
const fs = require('node:fs');

function replace(file, before, after) {
  const source = fs.readFileSync(file, 'utf8');

  if (source.includes(after)) {
    throw new Error(`${file} already contains this patch`);
  }
  if (!source.includes(before)) {
    throw new Error(`${file} does not match the expected Harbor source`);
  }

  fs.writeFileSync(file, source.replace(before, after));
}

const context = 'src/context/LiveContextProvider.tsx';
replace(
  context,
  'interface LiveStateContextProps {',
  "const CAMERA_LAYOUT_STORAGE_KEY = 'harbor.cameraGallery.verticalLayout';\n\ninterface LiveStateContextProps {",
);
replace(context, '  isSortable: boolean;\n  monitors:', '  isSortable: boolean;\n  isVerticalLayout: boolean;\n  monitors:');
replace(context, '  setIsSortable: Dispatch<SetStateAction<boolean>>;\n  setMonitors:', '  setIsSortable: Dispatch<SetStateAction<boolean>>;\n  setIsVerticalLayout: Dispatch<SetStateAction<boolean>>;\n  setMonitors:');
replace(context, '  isSortable: false,\n  monitors:', '  isSortable: false,\n  isVerticalLayout: false,\n  monitors:');
replace(context, '  setIsSortable: () => {},\n  setMonitors:', '  setIsSortable: () => {},\n  setIsVerticalLayout: () => {},\n  setMonitors:');
replace(
  context,
  '  const [isSortable, setIsSortable] = useState(false);\n  const [isShowingProfile',
  `  const [isSortable, setIsSortable] = useState(false);
  const [isVerticalLayout, setIsVerticalLayout] = useState(() => {
    try {
      return localStorage.getItem(CAMERA_LAYOUT_STORAGE_KEY) === 'true';
    } catch {
      return false;
    }
  });
  const [isShowingProfile`,
);
replace(
  context,
  '  }, [cameras]);\n\n  useEffect(() => {',
  `  }, [cameras]);

  useEffect(() => {
    try {
      localStorage.setItem(CAMERA_LAYOUT_STORAGE_KEY, String(isVerticalLayout));
    } catch {
      // Keep the selected layout for the current session if storage is unavailable.
    }
  }, [isVerticalLayout]);

  useEffect(() => {`,
);
replace(context, '        isSortable,\n        monitors,', '        isSortable,\n        isVerticalLayout,\n        monitors,');
replace(context, '        setIsSortable,\n        setMonitors,', '        setIsSortable,\n        setIsVerticalLayout,\n        setMonitors,');

const titleBar = 'src/titleBar/TitleBar.tsx';
replace(
  titleBar,
  '    isSortable,\n    setIsShowingProfile,\n    setIsShowingSettings,\n    setIsSortable,\n    visibleCameras,',
  '    isSortable,\n    isVerticalLayout,\n    setIsShowingProfile,\n    setIsShowingSettings,\n    setIsSortable,\n    setIsVerticalLayout,\n    visibleCameras,',
);
replace(
  titleBar,
  `        {isSortEnabled && (
          <button
            className="btn btn-link d-flex text-decoration-none p-0 ms-2"
            name="toggle_sort"`,
  `        {isSortEnabled && (
          <button
            aria-label={
              isVerticalLayout
                ? 'Show cameras in a grid'
                : 'Stack cameras vertically'
            }
            aria-pressed={isVerticalLayout}
            className="btn btn-link d-flex text-decoration-none p-0 ms-2"
            name="toggle_camera_layout"
            onClick={() => setIsVerticalLayout((prev) => !prev)}
            title={
              isVerticalLayout
                ? 'Show cameras in a grid'
                : 'Stack cameras vertically'
            }
          >
            <div
              className={classNames(
                'action d-flex align-items-center justify-content-center pt-1',
                {
                  'text-body': !isVerticalLayout,
                  'text-primary': isVerticalLayout,
                },
              )}
            >
              <Icon
                className={classNames({ 'text-primary': isVerticalLayout })}
                name="Reorder1"
                size={16}
              />
            </div>
          </button>
        )}

        {isSortEnabled && (
          <button
            className="btn btn-link d-flex text-decoration-none p-0 ms-2"
            name="toggle_sort"`,
);

const gallery = 'src/streaming/CameraGallery.tsx';
replace(gallery, '  cameraId?: string,\n): View => {', '  cameraId?: string,\n  isVerticalLayout = false,\n): View => {');
replace(gallery, '    case 3:\n      return View.Triple;', '    case 3:\n      return isVerticalLayout ? View.Grid : View.Triple;');
replace(gallery, '    isSortable,\n    monitors,', '    isSortable,\n    isVerticalLayout,\n    monitors,');
replace(
  gallery,
  '    if (!viewingHeight || !viewingWidth) return;\n\n    return calculateVideoLayout(',
  `    if (!viewingHeight || !viewingWidth) return;

    if (isVerticalLayout) {
      return { columns: 1, rows: visibleCameras.length };
    }

    return calculateVideoLayout(`,
);
replace(gallery, '  }, [visibleCameras, viewingHeight, viewingWidth]);', '  }, [isVerticalLayout, visibleCameras, viewingHeight, viewingWidth]);');
replace(gallery, 'container-${getView(visibleCameras.length, focusedCamera)}', 'container-${getView(visibleCameras.length, focusedCamera, undefined, isVerticalLayout)}');
replace(gallery, '              camera.id,\n            );', '              camera.id,\n              isVerticalLayout,\n            );');
NODE

# Keep the installed app's runtime dependencies intact. The ASAR does not ship
# development tooling, and those packages must not be included when repacking.
readonly LIVEKIT_CLIENT_VERSION="$(node -p "require('./node_modules/livekit-client/package.json').version")"
readonly LIVEKIT_COMPONENTS_REACT_VERSION="$(node -p "require('./node_modules/@livekit/components-react/package.json').version")"
mv node_modules "$WORK_DIR/runtime-node_modules"

echo "Installing temporary build dependencies..."
npm install --include=dev --no-save --package-lock=false --force \
  "livekit-client@$LIVEKIT_CLIENT_VERSION" \
  "@livekit/components-react@$LIVEKIT_COMPONENTS_REACT_VERSION"

echo "Building frontend and Electron files..."
npm run build
npm run electron-build

rm -rf node_modules
mv "$WORK_DIR/runtime-node_modules" node_modules

echo "Packing updated app.asar..."
"${ASAR_BIN[@]}" pack "$WORK_DIR/app" "$WORK_DIR/app.asar"
"${ASAR_BIN[@]}" list "$WORK_DIR/app.asar" | grep -q 'src/streaming/CameraGallery.tsx'

echo "Backing up original archive to $BACKUP_PATH"
cp "$APP_ASAR" "$BACKUP_PATH"
mv "$WORK_DIR/app.asar" "$APP_ASAR"

echo "Ad-hoc signing the modified Harbor app..."
codesign --force --deep --sign - "$APP_PATH"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

echo "Patched Harbor successfully. Backup: $BACKUP_PATH"
