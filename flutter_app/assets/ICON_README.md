# RangeRep swing mark

The approved pine and lime artwork is stored in icon.png as an opaque 1024 × 1024 RGB master. Both iOS and the launch screen use this file. Android adaptive icons use icon_foreground.png over #091F19 with the default launcher inset. The earlier Phase Arc vector is archived separately.

After generating the platform projects, run dart run flutter_launcher_icons and dart run flutter_native_splash:create from flutter_app. Keep remove_alpha_ios enabled.
