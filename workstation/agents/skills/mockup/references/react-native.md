# React Native application

## Where the design system lives

- A theme or tokens module: `theme.ts`, `tokens.ts`, `constants/Colors.ts`,
  `constants/theme.ts`, often used through a hook such as `useTheme` or
  `useThemeColor`.
- A styling library and its configuration: NativeWind (`tailwind.config.js`),
  Tamagui (`tamagui.config.ts`), Unistyles, Restyle, React Native Paper,
  gluestack. Check `package.json` for which one is installed.
- The project's own components (`components/`, `components/ui/`) and their
  `StyleSheet.create` blocks. Sizes there are density-independent points.
- Navigation: React Navigation or Expo Router options (header style, tab bar
  style) define the bars around each screen.
- Fonts: `useFonts`/`expo-font` calls or the `assets/fonts` directory. With
  none, text uses the system font: San Francisco on iOS, Roboto on Android.

## What the platform cannot do, or does differently

Check the React Native version in `package.json` and its documentation before
relying on a style property: support has grown a lot between versions, and
part of it depends on the New Architecture being enabled.

- **Layout** is flexbox only, with `flexDirection: column` as the default.
  There is no CSS grid, no float and no `position: fixed`. A grid is rows of
  flex items or a list with `numColumns`.
- **No hover** on touch devices. States are idle, pressed, focused, selected
  and disabled. Anything an option reveals on hover needs another trigger.
- **Shadows** differ by platform: shadow properties on iOS, `elevation` on
  Android. `boxShadow` exists only in recent versions. Keep shadows simple
  and soft, or use a border or a surface colour instead.
- **Gradients, blur and SVG** need a library (`expo-linear-gradient`,
  `expo-blur`, `react-native-svg`) unless the installed version supports them
  natively. Use them only when the library is in `package.json`, or note it
  as a new dependency.
- **Text** lives in `Text` components and does not inherit styles from
  `View`. Truncation is by line count (`numberOfLines`), with no multi-line
  CSS tricks.
- **Screen furniture** is native: the status bar, the notch or island, the
  home indicator, the keyboard, the navigation header and the tab bar. Content
  stays inside the safe area.
- **Touch targets** are at least 44 pt on iOS and 48 dp on Android.
- **Platform conventions** differ (back navigation, sheets, pickers,
  switches). Mock the platform the user works on, and name the other one's
  differences in the note when the option depends on them.
- **Gestures and animation** beyond the basics need
  `react-native-gesture-handler` and `react-native-reanimated`.

## Drawing it

Draw each option inside a phone frame at a real logical size: 390 x 844 for a
current iPhone, 412 x 915 for a current Android phone, unless the project
targets a tablet. Include the status bar, the safe-area insets, the
navigation header and the tab bar when the screen has them, built from the
project's navigation options.

Write the stand-in components with flexbox only, column direction, so the
mockup cannot drift into a layout the real code cannot have. Use the system
font stack of the mocked platform when the project loads no font.
