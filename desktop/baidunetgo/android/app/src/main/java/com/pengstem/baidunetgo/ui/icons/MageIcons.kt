package com.pengstem.baidunetgo.ui.icons

import androidx.annotation.DrawableRes
import com.pengstem.baidunetgo.R

/**
 * The app's interface glyphs, taken from [Mage Icons](https://mageicons.com/).
 *
 * The vector drawables in `res/drawable/mage_*.xml` are converted from the
 * official SVGs (24 x 24 grid, 1.5 px round strokes) in
 * https://github.com/Mage-Icons/mage-icons at commit
 * eef3df3c9690256e0c4a2170c335c83f004e236c; the path data is unchanged.
 * Mage Icons is licensed under the Apache License 2.0: the full licence and
 * the icon-by-icon source list ship in `assets/licenses/mage-icons/`.
 *
 * Only the glyphs the app draws are bundled; each entry names the original
 * SVG file (the icon's name in the Mage Icons library, spaces removed here).
 *
 * Call-site mapping — the old Material icon name (as used through `Icons.`)
 * to the replacement property in this object:
 *
 * | Old Material icon name | MageIcons property |
 * | --- | --- |
 * | `Icons.AutoMirrored.Filled.ArrowBack` | `MageIcons.ArrowLeft` |
 * | `Icons.AutoMirrored.Filled.HelpOutline` | `MageIcons.QuestionCircle` |
 * | `Icons.AutoMirrored.Filled.InsertDriveFile` | `MageIcons.File` |
 * | `Icons.AutoMirrored.Filled.KeyboardArrowRight` | `MageIcons.ChevronRight` |
 * | `Icons.AutoMirrored.Filled.List` | `MageIcons.Checklist` |
 * | `Icons.AutoMirrored.Filled.Logout` | `MageIcons.Logout` |
 * | `Icons.AutoMirrored.Filled.OpenInNew` | `MageIcons.ExternalLink` |
 * | `Icons.Filled.AccountCircle` | `MageIcons.UserCircle` |
 * | `Icons.Filled.Add` | `MageIcons.Plus` |
 * | `Icons.Filled.AddCircle` | `MageIcons.PlusCircle` |
 * | `Icons.Filled.ArrowDropDown` | `MageIcons.CaretDown` |
 * | `Icons.Filled.Check` | `MageIcons.Check` |
 * | `Icons.Filled.CheckCircle` | `MageIcons.CheckCircle` |
 * | `Icons.Filled.Close` | `MageIcons.Multiply` |
 * | `Icons.Filled.Cloud` | `MageIcons.Box` |
 * | `Icons.Filled.CloudOff` | `MageIcons.BoxCross` |
 * | `Icons.Filled.CloudUpload` | `MageIcons.BoxUpload` |
 * | `Icons.Filled.ContentCopy` | `MageIcons.Copy` |
 * | `Icons.Filled.CreateNewFolder` | `MageIcons.FolderPlus` |
 * | `Icons.Filled.DeleteOutline` | `MageIcons.Trash` |
 * | `Icons.Filled.DeleteSweep` | `MageIcons.Trash2` |
 * | `Icons.Filled.Edit` | `MageIcons.Edit` |
 * | `Icons.Filled.EnhancedEncryption` | `MageIcons.SecurityShield` |
 * | `Icons.Filled.ErrorOutline` | `MageIcons.ExclamationCircle` |
 * | `Icons.Filled.ExpandMore` | `MageIcons.ChevronDown` |
 * | `Icons.Filled.Folder` | `MageIcons.Folder` |
 * | `Icons.Filled.FolderOpen` | `MageIcons.FolderOpen` |
 * | `Icons.Filled.FolderZip` | `MageIcons.Archive` |
 * | `Icons.Filled.GridView` | `MageIcons.LayoutGrid` |
 * | `Icons.Filled.Group` | `MageIcons.Users` |
 * | `Icons.Filled.Image` | `MageIcons.Image` |
 * | `Icons.Filled.Info` | `MageIcons.InformationCircle` |
 * | `Icons.Filled.Key` | `MageIcons.Key` |
 * | `Icons.Filled.KeyboardArrowUp` | `MageIcons.ChevronUp` |
 * | `Icons.Filled.Link` | `MageIcons.Link` |
 * | `Icons.Filled.Lock` | `MageIcons.Lock` |
 * | `Icons.Filled.MoreVert` | `MageIcons.Dots` |
 * | `Icons.Filled.Movie` | `MageIcons.Video` |
 * | `Icons.Filled.MusicNote` | `MageIcons.Music` |
 * | `Icons.Filled.NoteAdd` | `MageIcons.FilePlus` |
 * | `Icons.Filled.Notifications` | `MageIcons.NotificationBell` |
 * | `Icons.Filled.Phone` | `MageIcons.Phone` |
 * | `Icons.Filled.PhotoLibrary` | `MageIcons.Image` |
 * | `Icons.Filled.PictureAsPdf` | `MageIcons.FileText` |
 * | `Icons.Filled.PlayArrow` | `MageIcons.Play` |
 * | `Icons.Filled.QrCode2` | `MageIcons.QrCode` |
 * | `Icons.Filled.Refresh` | `MageIcons.Refresh` |
 * | `Icons.Filled.Save` | `MageIcons.Save` |
 * | `Icons.Filled.Schedule` | `MageIcons.Clock` |
 * | `Icons.Filled.Search` | `MageIcons.Search` |
 * | `Icons.Filled.Settings` | `MageIcons.Settings` |
 * | `Icons.Filled.Share` | `MageIcons.Share` |
 * | `Icons.Filled.SkipNext` | `MageIcons.Next` |
 * | `Icons.Filled.Sort` | `MageIcons.Arrowlist` |
 * | `Icons.Filled.StopCircle` | `MageIcons.StopCircle` |
 * | `Icons.Filled.SwapVert` | `MageIcons.Exchange` |
 * | `Icons.Filled.UploadFile` | `MageIcons.Upload` |
 * | `Icons.Filled.VerifiedUser` | `MageIcons.VerifiedCheck` |
 * | `Icons.Filled.Visibility` | `MageIcons.Eye` |
 * | `Icons.Filled.VisibilityOff` | `MageIcons.EyeOff` |
 * | `Icons.Filled.Warning` | `MageIcons.ExclamationTriangle` |
 * | `Icons.Filled.Wifi` | `MageIcons.Wifi` |
 */
object MageIcons {
    /** Mage Icons “Package Box” (`svg/stroke/Package Box.svg`). */
    @DrawableRes val Archive: Int = R.drawable.mage_archive

    /** Mage Icons “Arrow Left” (`svg/stroke/Arrow Left.svg`). */
    @DrawableRes val ArrowLeft: Int = R.drawable.mage_arrow_left

    /** Mage Icons “Arrowlist” (`svg/stroke/Arrowlist.svg`). */
    @DrawableRes val Arrowlist: Int = R.drawable.mage_arrowlist

    /** Mage Icons “Box” (`svg/stroke/Box.svg`). */
    @DrawableRes val Box: Int = R.drawable.mage_box

    /** Mage Icons “Box Cross” (`svg/stroke/Box Cross.svg`). */
    @DrawableRes val BoxCross: Int = R.drawable.mage_box_cross

    /** Mage Icons “Box Upload” (`svg/stroke/Box Upload.svg`). */
    @DrawableRes val BoxUpload: Int = R.drawable.mage_box_upload

    /** Mage Icons “Caret Down” (`svg/stroke/Caret Down.svg`). */
    @DrawableRes val CaretDown: Int = R.drawable.mage_caret_down

    /** Mage Icons “Check” (`svg/stroke/Check.svg`). */
    @DrawableRes val Check: Int = R.drawable.mage_check

    /** Mage Icons “Check Circle” (`svg/stroke/Check Circle.svg`). */
    @DrawableRes val CheckCircle: Int = R.drawable.mage_check_circle

    /** Mage Icons “Checklist” (`svg/stroke/Checklist.svg`). */
    @DrawableRes val Checklist: Int = R.drawable.mage_checklist

    /** Mage Icons “Chevron Down” (`svg/stroke/Chevron Down.svg`). */
    @DrawableRes val ChevronDown: Int = R.drawable.mage_chevron_down

    /** Mage Icons “Chevron Right” (`svg/stroke/Chevron Right.svg`). */
    @DrawableRes val ChevronRight: Int = R.drawable.mage_chevron_right

    /** Mage Icons “Chevron Up” (`svg/stroke/Chevron Up.svg`). */
    @DrawableRes val ChevronUp: Int = R.drawable.mage_chevron_up

    /** Mage Icons “Clock” (`svg/stroke/Clock.svg`). */
    @DrawableRes val Clock: Int = R.drawable.mage_clock

    /** Mage Icons “Copy” (`svg/stroke/Copy.svg`). */
    @DrawableRes val Copy: Int = R.drawable.mage_copy

    /** Mage Icons “Dots” (`svg/stroke/Dots.svg`). */
    @DrawableRes val Dots: Int = R.drawable.mage_dots

    /** Mage Icons “Edit Pen” (`svg/stroke/Edit Pen.svg`). */
    @DrawableRes val Edit: Int = R.drawable.mage_edit_pen

    /** Mage Icons “Exchange A” (`svg/stroke/Exchange A.svg`). */
    @DrawableRes val Exchange: Int = R.drawable.mage_exchange_a

    /** Mage Icons “Exclamation Circle” (`svg/stroke/Exclamation Circle.svg`). */
    @DrawableRes val ExclamationCircle: Int = R.drawable.mage_exclamation_circle

    /** Mage Icons “Exclamation Triangle” (`svg/stroke/Exclamation Triangle.svg`). */
    @DrawableRes val ExclamationTriangle: Int = R.drawable.mage_exclamation_triangle

    /** Mage Icons “External Link” (`svg/stroke/External Link.svg`). */
    @DrawableRes val ExternalLink: Int = R.drawable.mage_external_link

    /** Mage Icons “Eye” (`svg/stroke/Eye.svg`). */
    @DrawableRes val Eye: Int = R.drawable.mage_eye

    /** Mage Icons “Eye Off” (`svg/stroke/Eye Off.svg`). */
    @DrawableRes val EyeOff: Int = R.drawable.mage_eye_off

    /** Mage Icons “File” (`svg/stroke/File.svg`). */
    @DrawableRes val File: Int = R.drawable.mage_file

    /** Mage Icons “File Plus” (`svg/stroke/File Plus.svg`). */
    @DrawableRes val FilePlus: Int = R.drawable.mage_file_plus

    /** Mage Icons “File 2” (`svg/stroke/File 2.svg`). */
    @DrawableRes val FileText: Int = R.drawable.mage_file_text

    /** Mage Icons “Folder” (`svg/stroke/Folder.svg`). */
    @DrawableRes val Folder: Int = R.drawable.mage_folder

    /** Mage Icons “Folder Open” (`svg/stroke/Folder Open.svg`). */
    @DrawableRes val FolderOpen: Int = R.drawable.mage_folder_open

    /** Mage Icons “Folder Plus” (`svg/stroke/Folder Plus.svg`). */
    @DrawableRes val FolderPlus: Int = R.drawable.mage_folder_plus

    /** Mage Icons “Image” (`svg/stroke/Image.svg`). */
    @DrawableRes val Image: Int = R.drawable.mage_image

    /** Mage Icons “Information Circle” (`svg/stroke/Information Circle.svg`). */
    @DrawableRes val InformationCircle: Int = R.drawable.mage_information_circle

    /** Mage Icons “Key” (`svg/stroke/Key.svg`). */
    @DrawableRes val Key: Int = R.drawable.mage_key

    /** Mage Icons “Layout Grid” (`svg/stroke/Layout Grid.svg`). */
    @DrawableRes val LayoutGrid: Int = R.drawable.mage_layout_grid

    /** Mage Icons “Link” (`svg/stroke/Link.svg`). */
    @DrawableRes val Link: Int = R.drawable.mage_link

    /** Mage Icons “Lock” (`svg/stroke/Lock.svg`). */
    @DrawableRes val Lock: Int = R.drawable.mage_lock

    /** Mage Icons “Logout” (`svg/stroke/Logout.svg`). */
    @DrawableRes val Logout: Int = R.drawable.mage_logout

    /** Mage Icons “Multiply” (`svg/stroke/Multiply.svg`). */
    @DrawableRes val Multiply: Int = R.drawable.mage_multiply

    /** Mage Icons “Music” (`svg/stroke/Music.svg`). */
    @DrawableRes val Music: Int = R.drawable.mage_music

    /** Mage Icons “Next” (`svg/stroke/Next.svg`). */
    @DrawableRes val Next: Int = R.drawable.mage_next

    /** Mage Icons “Notification Bell” (`svg/stroke/Notification Bell.svg`). */
    @DrawableRes val NotificationBell: Int = R.drawable.mage_notification_bell

    /** Mage Icons “Phone” (`svg/stroke/Phone.svg`). */
    @DrawableRes val Phone: Int = R.drawable.mage_phone

    /** Mage Icons “Play” (`svg/stroke/Play.svg`). */
    @DrawableRes val Play: Int = R.drawable.mage_play

    /** Mage Icons “Plus” (`svg/stroke/Plus.svg`). */
    @DrawableRes val Plus: Int = R.drawable.mage_plus

    /** Mage Icons “Plus Circle” (`svg/stroke/Plus Circle.svg`). */
    @DrawableRes val PlusCircle: Int = R.drawable.mage_plus_circle

    /** Mage Icons “QR Code” (`svg/stroke/QR Code.svg`). */
    @DrawableRes val QrCode: Int = R.drawable.mage_qr_code

    /** Mage Icons “Question Mark Circle” (`svg/stroke/Question Mark Circle.svg`). */
    @DrawableRes val QuestionCircle: Int = R.drawable.mage_question_mark_circle

    /** Mage Icons “Refresh” (`svg/stroke/Refresh.svg`). */
    @DrawableRes val Refresh: Int = R.drawable.mage_refresh

    /** Mage Icons “Save Floppy” (`svg/stroke/Save Floppy.svg`). */
    @DrawableRes val Save: Int = R.drawable.mage_save_floppy

    /** Mage Icons “Search” (`svg/stroke/Search.svg`). */
    @DrawableRes val Search: Int = R.drawable.mage_search

    /** Mage Icons “Security Shield” (`svg/stroke/Security Shield.svg`). */
    @DrawableRes val SecurityShield: Int = R.drawable.mage_security_shield

    /** Mage Icons “Settings” (`svg/stroke/Settings.svg`). */
    @DrawableRes val Settings: Int = R.drawable.mage_settings

    /** Mage Icons “Share” (`svg/stroke/Share.svg`). */
    @DrawableRes val Share: Int = R.drawable.mage_share

    /** Mage Icons “Stop Circle” (`svg/stroke/Stop Circle.svg`). */
    @DrawableRes val StopCircle: Int = R.drawable.mage_stop_circle

    /** Mage Icons “Trash” (`svg/stroke/Trash.svg`). */
    @DrawableRes val Trash: Int = R.drawable.mage_trash

    /** Mage Icons “Trash 2” (`svg/stroke/Trash 2.svg`). */
    @DrawableRes val Trash2: Int = R.drawable.mage_trash2

    /** Mage Icons “Upload” (`svg/stroke/Upload.svg`). */
    @DrawableRes val Upload: Int = R.drawable.mage_upload

    /** Mage Icons “User Circle” (`svg/stroke/User Circle.svg`). */
    @DrawableRes val UserCircle: Int = R.drawable.mage_user_circle

    /** Mage Icons “Users” (`svg/stroke/Users.svg`). */
    @DrawableRes val Users: Int = R.drawable.mage_users

    /** Mage Icons “Verified Check” (`svg/stroke/Verified Check.svg`). */
    @DrawableRes val VerifiedCheck: Int = R.drawable.mage_verified_check

    /** Mage Icons “Video” (`svg/stroke/Video.svg`). */
    @DrawableRes val Video: Int = R.drawable.mage_video

    /** Mage Icons “Wifi” (`svg/stroke/Wifi.svg`). */
    @DrawableRes val Wifi: Int = R.drawable.mage_wifi

    /** Mage Icons “ZoomOut” (`svg/stroke/Search.svg` lens and handle with a minus bar inside the lens). */
    @DrawableRes val ZoomOut: Int = R.drawable.mage_zoom_out
}
