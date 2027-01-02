# Mage Icons — bundled licence and provenance

The app's interface icons are from **Mage Icons** (`https://mageicons.com/`), an open-source icon system by MageIcons, licensed under the **Apache License 2.0** (see `License.txt` in this folder, copied verbatim from the upstream repository).

## Source

- Website: https://mageicons.com/
- Repository: https://github.com/Mage-Icons/mage-icons
- Pinned commit: `eef3df3c9690256e0c4a2170c335c83f004e236c`
- Icon source directory: `svg/stroke/` (24 × 24 grid, 1.5 px round stroke; four icons use a 2 px dot)
- Downloaded: 2026-12-26 (Asia/Shanghai)

## What is bundled

61 icons are converted from upstream SVGs into Android vector drawables in `app/src/main/res/drawable/mage_<name>.xml` and exposed through `com.pengstem.baidunetgo.ui.icons.MageIcons`, plus one app-composed derivative `MageIcons.ZoomOut` (`mage_zoom_out.xml`, the `Search.svg` lens and handle with a minus bar added inside the lens, used for zoom out alongside `MageIcons.Plus` for zoom in). Only the icons the UI draws are included. The original SVG files are not shipped; the conversion is mechanical:

- each `<path>` keeps its `d`, `stroke-width`, `stroke-linecap` and `stroke-linejoin` unchanged; `stroke-color` is black and the runtime `Icon` tint recolours it;
- `<rect>` (only `Layout Grid`) is expanded to an equivalent rounded-rectangle path;
- `stroke-miterlimit`, when present upstream, is preserved.

For the 61 verbatim conversions listed below, no icon was redrawn, simplified, stretched or synthesised. The single derived glyph `MageIcons.ZoomOut` is documented separately below.

## Icons and source files

| App name | Mage Icons file | Source (at the pinned commit) | SHA-256 of the upstream SVG |
| --- | --- | --- | --- |
| `MageIcons.Archive` | `Package Box.svg` | [svg/stroke/Package Box.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Package%20Box.svg) | `694c0cdbe7b73ad8ea9dfad52f12336593166e5f6e9d9109c23ec90d3dd5c0c3` |
| `MageIcons.ArrowLeft` | `Arrow Left.svg` | [svg/stroke/Arrow Left.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Arrow%20Left.svg) | `69c09115736fe7f381eefc1883909b7685f0ec3de874a7c66c6a30b7713e709c` |
| `MageIcons.Arrowlist` | `Arrowlist.svg` | [svg/stroke/Arrowlist.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Arrowlist.svg) | `26876dc60c8222c962a37398c19a56b7765987f593084828eaabf4b14153739d` |
| `MageIcons.Box` | `Box.svg` | [svg/stroke/Box.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Box.svg) | `e0b8e9186dfdaf1e388a4963df2563e56abad5546edddca9a1f0a54ed34298b9` |
| `MageIcons.BoxCross` | `Box Cross.svg` | [svg/stroke/Box Cross.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Box%20Cross.svg) | `07fcafc778f1e9252322670fa46a586c2fa347fcf83588f3f08d5435956d40c8` |
| `MageIcons.BoxUpload` | `Box Upload.svg` | [svg/stroke/Box Upload.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Box%20Upload.svg) | `f474e5d52fa4d6711d33c29170fbfeee211e93631c2cfd88c015abf6db056e85` |
| `MageIcons.CaretDown` | `Caret Down.svg` | [svg/stroke/Caret Down.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Caret%20Down.svg) | `33fd7f03c3287f980894ff7c944c4d4936a8719e79bea6058783648339fbf3e8` |
| `MageIcons.Check` | `Check.svg` | [svg/stroke/Check.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Check.svg) | `34649155044a0efc983fa30b72fe77259b7dd42334e0a449c4d2c146dd94b5f6` |
| `MageIcons.CheckCircle` | `Check Circle.svg` | [svg/stroke/Check Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Check%20Circle.svg) | `e1c873fc07f5d0fa37cfe5c25ce80cb01ede4da6979cd4dd0b39c9a16a86014d` |
| `MageIcons.Checklist` | `Checklist.svg` | [svg/stroke/Checklist.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Checklist.svg) | `b4710b89069e4d842f157023289088b83fe244233f4d198dd88684f765608aef` |
| `MageIcons.ChevronDown` | `Chevron Down.svg` | [svg/stroke/Chevron Down.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Chevron%20Down.svg) | `f3ac9d90119243dbbbc0a300dc84eba7d18dd911acd3607bbd6aa8bed4974ee5` |
| `MageIcons.ChevronRight` | `Chevron Right.svg` | [svg/stroke/Chevron Right.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Chevron%20Right.svg) | `f2b42936794c189db57f079b9cd62bdb212ff1f2ab2da78b14dd68e033688547` |
| `MageIcons.ChevronUp` | `Chevron Up.svg` | [svg/stroke/Chevron Up.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Chevron%20Up.svg) | `61a3352a0622076102fde4e4e349c8311e1c5ac4dd30c232aa577982b90ac6ef` |
| `MageIcons.Clock` | `Clock.svg` | [svg/stroke/Clock.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Clock.svg) | `320b58700666d508adce3fae2d4a0d2f76802150648a45b8cba26d71e94820b3` |
| `MageIcons.Copy` | `Copy.svg` | [svg/stroke/Copy.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Copy.svg) | `0de6225b068971841ffd59057196b8cae3a41d99599b10651aa5500a0a76bc20` |
| `MageIcons.Dots` | `Dots.svg` | [svg/stroke/Dots.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Dots.svg) | `d1d2dd14417928f9f3ee38894ab9c26af085e4105d2e708fe3c340253a8c484c` |
| `MageIcons.Edit` | `Edit Pen.svg` | [svg/stroke/Edit Pen.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Edit%20Pen.svg) | `03f9718393157b447804b2ea6e70a0237efcdae85347f8c26fe2e6167ce8fc31` |
| `MageIcons.Exchange` | `Exchange A.svg` | [svg/stroke/Exchange A.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Exchange%20A.svg) | `8a891c796b46526e4d13c36eb36cf59034b2530820dcf757236ac51bbaeba47a` |
| `MageIcons.ExclamationCircle` | `Exclamation Circle.svg` | [svg/stroke/Exclamation Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Exclamation%20Circle.svg) | `9b57ab6b961c59e348a97b15b1c8fbf0f3438bcefc77a83852df31fcacbc75cb` |
| `MageIcons.ExclamationTriangle` | `Exclamation Triangle.svg` | [svg/stroke/Exclamation Triangle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Exclamation%20Triangle.svg) | `80caf9e64c7db00ad608969bdb7cfa1b9b910b9e25c385aea615541f9c6b9bce` |
| `MageIcons.ExternalLink` | `External Link.svg` | [svg/stroke/External Link.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/External%20Link.svg) | `9fc6cc13a5f58a98a1f93b728c062676e5ebd9c2b32ca454b23b086f1be08d1d` |
| `MageIcons.Eye` | `Eye.svg` | [svg/stroke/Eye.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Eye.svg) | `7f3894731359cd3280895154c1681adad95fac6b0c347003ff7ce14289ebd271` |
| `MageIcons.EyeOff` | `Eye Off.svg` | [svg/stroke/Eye Off.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Eye%20Off.svg) | `cb7b32b6a60126827417c21fa149becc4683c55e010003e93a970caf95739345` |
| `MageIcons.File` | `File.svg` | [svg/stroke/File.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/File.svg) | `32ee953c836674f3988a18a4c186049fbbccf1266a2ed17bf0513b1396435c76` |
| `MageIcons.FilePlus` | `File Plus.svg` | [svg/stroke/File Plus.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/File%20Plus.svg) | `03878d76e3d75238ec10ea052c3f8dc2a62ea4ac2d0700e5ffb096d252b164bb` |
| `MageIcons.FileText` | `File 2.svg` | [svg/stroke/File 2.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/File%202.svg) | `27319c5263ebd8a67f0eeaeefe8968e05e112265edb236dc38d00041f701adbf` |
| `MageIcons.Folder` | `Folder.svg` | [svg/stroke/Folder.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Folder.svg) | `180a8de388d0b80b7157dfb4130d1e9d2af5a894022ca78d8486324b9c1adf50` |
| `MageIcons.FolderOpen` | `Folder Open.svg` | [svg/stroke/Folder Open.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Folder%20Open.svg) | `0cd7b855ef1ef50683ffdbf357c7771ad5df6c36d6f3ce59c3231104c5e9ed28` |
| `MageIcons.FolderPlus` | `Folder Plus.svg` | [svg/stroke/Folder Plus.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Folder%20Plus.svg) | `d924bbf517fabd8f5c8f50591f4ade88a2e51653f82bd05e2012d403dfdd430d` |
| `MageIcons.Image` | `Image.svg` | [svg/stroke/Image.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Image.svg) | `a7f7752ed0f560683f1f11d45d8d098096ca4fe593eaf9cae83a72b4f749f02f` |
| `MageIcons.InformationCircle` | `Information Circle.svg` | [svg/stroke/Information Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Information%20Circle.svg) | `fbad332e8f6be64f4d03449d2e14d069a18a7852a7e8983484dc3614bab7e286` |
| `MageIcons.Key` | `Key.svg` | [svg/stroke/Key.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Key.svg) | `c12cf90459392ecf2d915393998d97741d7f2d285334544cbdcef4daba1928e3` |
| `MageIcons.LayoutGrid` | `Layout Grid.svg` | [svg/stroke/Layout Grid.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Layout%20Grid.svg) | `09c17e52d910ead42bfed037988ccf920704d1e7ebd253016771c5c70a62f02d` |
| `MageIcons.Link` | `Link.svg` | [svg/stroke/Link.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Link.svg) | `806f2c6ed4d51c58deac14eaf1c6ac14e13895dad71a0cf4ae23c8487600377b` |
| `MageIcons.Lock` | `Lock.svg` | [svg/stroke/Lock.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Lock.svg) | `8e7ea29c78ac26a2fb04d394b6c2dbc85b72878dd51d2ab97092c0358673f2e1` |
| `MageIcons.Logout` | `Logout.svg` | [svg/stroke/Logout.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Logout.svg) | `745c541cfd941797ff5314426e618132c8b5120e51d76a8c18b4bbfbba1766c3` |
| `MageIcons.Multiply` | `Multiply.svg` | [svg/stroke/Multiply.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Multiply.svg) | `66536b719357be2420e8e7e22c3a207c2424f44ae89cc9bb861b113e1dd978d1` |
| `MageIcons.Music` | `Music.svg` | [svg/stroke/Music.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Music.svg) | `4ca57695bac9747991962cb2b292f36ec575024ddf86506521d78f78ded66d5a` |
| `MageIcons.Next` | `Next.svg` | [svg/stroke/Next.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Next.svg) | `a8932d889e5ef9136475ae6aa30f8b81075bb8bb5b525dc8b0a9c9f024c64a05` |
| `MageIcons.NotificationBell` | `Notification Bell.svg` | [svg/stroke/Notification Bell.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Notification%20Bell.svg) | `2a038f65b3410f4201fd1f73a6256d84f44c32d1bfaf2216de5dbf7732ef584c` |
| `MageIcons.Phone` | `Phone.svg` | [svg/stroke/Phone.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Phone.svg) | `2d4f70afbc3484e059ac0e1470dbbde688e23caa88a6a3424ba61e1d0002bc98` |
| `MageIcons.Play` | `Play.svg` | [svg/stroke/Play.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Play.svg) | `e806f5fcb08f4429543c92129b6422ef0991b760f5a0333e97960f50e3d4ec2c` |
| `MageIcons.Plus` | `Plus.svg` | [svg/stroke/Plus.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Plus.svg) | `72ba1ca696dd876d09b9958b074aca990df44df4fc7105b3bdd8ccb150b78fd7` |
| `MageIcons.PlusCircle` | `Plus Circle.svg` | [svg/stroke/Plus Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Plus%20Circle.svg) | `030af810de3c36adba2268afeafb97c2285f4d94806ff5d460460620a1a062cb` |
| `MageIcons.QrCode` | `QR Code.svg` | [svg/stroke/QR Code.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/QR%20Code.svg) | `02909f7615e8a7d5857c13c5fc6fbea8e5737e626c4310528920b0c5c398d6c5` |
| `MageIcons.QuestionCircle` | `Question Mark Circle.svg` | [svg/stroke/Question Mark Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Question%20Mark%20Circle.svg) | `0dd9c181afbb8fbec9785880c292e4c4b5633e062b8d617d538fac1c46e00aa7` |
| `MageIcons.Refresh` | `Refresh.svg` | [svg/stroke/Refresh.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Refresh.svg) | `3557825f6f11e8857bf1767d639620e1141e07e5b0f7a360c63e48457040e65f` |
| `MageIcons.Save` | `Save Floppy.svg` | [svg/stroke/Save Floppy.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Save%20Floppy.svg) | `777aeaf67d5628eb703543df94e319e950d6d067414c9f7c84cd349444855e74` |
| `MageIcons.Search` | `Search.svg` | [svg/stroke/Search.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Search.svg) | `59a773737984d50b3bddd6512fa465aa760a604bddb67bbd4b7e5da38ba43f23` |
| `MageIcons.SecurityShield` | `Security Shield.svg` | [svg/stroke/Security Shield.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Security%20Shield.svg) | `0b4aab33d76cc596adaa80950779a0f165f387a91838d41e006f146d5b80fd09` |
| `MageIcons.Settings` | `Settings.svg` | [svg/stroke/Settings.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Settings.svg) | `061b6e89b6c0a1c5ff108e813d2ae84b4491f51adbe33c4a1da48f143bf1eead` |
| `MageIcons.Share` | `Share.svg` | [svg/stroke/Share.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Share.svg) | `8ced991d74cce44a79a5b1ba6043a2333c3e0684ce5c488d67feb85e82498e51` |
| `MageIcons.StopCircle` | `Stop Circle.svg` | [svg/stroke/Stop Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Stop%20Circle.svg) | `02cb6fcadecfd11902738f4f8d82ca535e4da044ad384762c534383e2cdf47b1` |
| `MageIcons.Trash` | `Trash.svg` | [svg/stroke/Trash.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Trash.svg) | `eec9df738b6bb1b4e094bdb5bc598c7c13d0ca5c21893b446f4dec2ed81e0040` |
| `MageIcons.Trash2` | `Trash 2.svg` | [svg/stroke/Trash 2.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Trash%202.svg) | `67a2fb8dcd5b71d1dcf9fd9b150d6cc94711d3d6e79993f93cce853239efc8af` |
| `MageIcons.Upload` | `Upload.svg` | [svg/stroke/Upload.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Upload.svg) | `ce55c3111bf8ae7dee97cafb4e9ccdf635abdd9b05c458df0f9e3512cc32f34f` |
| `MageIcons.UserCircle` | `User Circle.svg` | [svg/stroke/User Circle.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/User%20Circle.svg) | `3f9943ec69a222aadc30973ec0783eb16fcdf43d72670dc84b2d66131401a899` |
| `MageIcons.Users` | `Users.svg` | [svg/stroke/Users.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Users.svg) | `8df4ca462bb415d89605b41c53f8738de465acfbd2c553f04ff2359d681b53cc` |
| `MageIcons.VerifiedCheck` | `Verified Check.svg` | [svg/stroke/Verified Check.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Verified%20Check.svg) | `622bb9df00ab13271f77bd59e4415c8f3da089ab240a919b8495ddd76ca44319` |
| `MageIcons.Video` | `Video.svg` | [svg/stroke/Video.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Video.svg) | `9c2ef58666f4c425366f53d7fe352a015aa096fe83f64b1a782dab1350f9ce1b` |
| `MageIcons.Wifi` | `Wifi.svg` | [svg/stroke/Wifi.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Wifi.svg) | `646c41495d932cd27caf65b34480d21f162869785e5dfe47bc72112ae3f9b10b` |

Derivative icon (not a verbatim upstream file, so no upstream file hash applies):

| App name | Derived from | Source (at the pinned commit) | Note |
| --- | --- | --- | --- |
| `MageIcons.ZoomOut` | `Search.svg` | [svg/stroke/Search.svg](https://github.com/Mage-Icons/mage-icons/blob/eef3df3c9690256e0c4a2170c335c83f004e236c/svg/stroke/Search.svg) | Keeps both `Search.svg` `<path>`s unchanged and adds one horizontal minus `<path>` (`M7.5 10.8H14`, same 1.5 px round stroke) inside the lens. |

## Licence summary

Mage Icons is free for personal and commercial use under Apache License 2.0. The project asks that the icons are not sold or redistributed under another name. The full licence text is in `License.txt`; the upstream `readme.md` is kept beside it. Attribution is given here and in the `MageIcons` source documentation.
