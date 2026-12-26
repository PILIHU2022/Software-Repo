package com.pengstem.baidunetgo.ui.theme

import androidx.compose.animation.core.FiniteAnimationSpec
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.MotionScheme

/**
 * Material 3 Expressive motion tokens for the components this app builds by
 * hand.
 *
 * The specs are read from material3's official [MotionScheme.expressive]
 * instead of restating spring constants here, so the custom segments, cards
 * and dialogs move with the same tokens `MaterialExpressiveTheme` installs for
 * Material's own components.
 */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
object ExpressiveMotion {

    private val scheme: MotionScheme = MotionScheme.expressive()

    fun <T> fastSpatial(): FiniteAnimationSpec<T> = scheme.fastSpatialSpec()

    fun <T> defaultSpatial(): FiniteAnimationSpec<T> = scheme.defaultSpatialSpec()

    fun <T> slowSpatial(): FiniteAnimationSpec<T> = scheme.slowSpatialSpec()

    fun <T> fastEffects(): FiniteAnimationSpec<T> = scheme.fastEffectsSpec()

    fun <T> defaultEffects(): FiniteAnimationSpec<T> = scheme.defaultEffectsSpec()
}
