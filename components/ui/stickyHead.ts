/**
 * Keeping a table's or a board's column headings on screen.
 *
 * Every long list in Atlas scrolled past its own headings: by the second
 * screenful you are reading a grid of numbers and company names with nothing
 * left to say which column is which.
 *
 * The fix is one scroll region per table, with the headings stuck to its top.
 * These two classes are a pair and only work together.
 *
 * Why not simply `sticky top-14` on the `th`, next to the `overflow-x-auto`
 * these wrappers already had? Because `overflow-x: auto` silently makes the
 * wrapper a scroll container on *both* axes — CSS promotes the other axis
 * from `visible` to `auto` — and a sticky child then sticks to that wrapper
 * rather than to the viewport. The wrapper never scrolls vertically, so the
 * heading rides up and off exactly as if nothing had been set.
 *
 * `overflow-y: clip` looks like the escape and is not: when the other axis is
 * a scrolling value, `clip` is *used* as `hidden`, which is still a scroll
 * container. Verified in the browser — the rule applied, the computed style
 * came back `hidden`, and the header still scrolled away.
 *
 * So the wrapper is made to scroll vertically on purpose, bounded to the
 * viewport, and the heading sticks to the top of it. The page itself scrolls
 * until the table reaches the top of the screen; from there the rows scroll
 * under their own headings.
 */

/**
 * On the scroll wrapper around a table or board.
 *
 * The height budget is the 56px app header plus roughly the page title and
 * filter rows above the table. `overscroll-contain` stops a flick at the end
 * of the rows from carrying on into the page behind it.
 */
export const SCROLL_X = 'overflow-auto max-h-[calc(100vh-11rem)] overscroll-contain';

/**
 * On each `th` — not on `thead`, which Safari still ignores for sticky.
 *
 * `top-0` because it sticks to the scroll wrapper, not the viewport, so the
 * app header is not in play here. `bg-surface` is structural, not decoration:
 * a sticky cell with a transparent background has rows scrolling through it.
 */
export const STICKY_HEAD = 'sticky top-0 z-20 bg-surface';
