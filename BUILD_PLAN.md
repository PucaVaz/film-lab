# Build plan

Rule for every step: the graded path (open PNG, run any op with sliders, original next to result,
save PNG) must keep working. Run Cmd+U before every push.

Every op gets: one Swift file in `Ops/`, its kernel in `Shaders/`, one line in `Operations.all`,
and at least one known-value test. Whoever writes an op should be able to explain its formula,
its parameters and its trap in the oral exam.

## Steps 1 to 9: written in PR #1, not yet compiled
Skeleton, all 17 operations, film chain, gallery editor and camera are written. Next: build on a Mac, fix compile errors, run the tests, then test on real photos.

## Step 2. The other point operations
Log transform, intensity slicing, histogram equalisation (histogram and CDF in Swift, remap on
the GPU), before/after histograms with Swift Charts.

## Step 3. Colour
RGB split and HSV split (greyed out on gray images).

## Step 4. Spatial filters
Add a neighbourhood kernel helper (window size parameter, edge handling by clamping).
Gaussian blur, unsharp mask, Laplacian, Sobel, min, max, median, adaptive median.

## Step 5. Noise
Gaussian noise and salt and pepper. Use a seed parameter so a demo is repeatable.

## Step 6. Frequency domain
vDSP 2D FFT (pad to a power of two), Gaussian and Butterworth low pass and high pass masks,
inverse FFT, crop back. Show the spectrum as an extra panel.

At this point all 17 are in. Test with large images to check timing for the UX point.

## Step 7. The film look chain
A `FilmStock` struct with the five stages built only from course ops:
tone (log, gamma, equalisation), colour (RGB/HSV), halation (threshold and slicing pick the
highlights, Gaussian and max spread them, red tint, add back), softness (Gaussian or Butterworth
low pass, unsharp mask), grain (Gaussian noise). Presets: Warm 400, Chrome 100, Cine 800T,
Mono 400, Faded 200, Disposable, Gold 200, Expired, No film.

## Step 8. Gallery editor
Film Roll grid, editor with tab 1 Film (stock plus the five stage sliders) and tab 2 Tools
(the screen from step 1). Import PNG lands in the Film Roll with No film.

## Step 9. Camera
AVCapture into Metal, the default film applied live, tap or swipe to switch film.
iPhone: iOS 7 Camera style with the 3x3 film grid. Mac: Photo Booth style (big preview,
red shutter, Effects grid, filmstrip of shots).

## Step 10. Polish
Timing display everywhere, error messages, app icon, a demo run on the Mac used for grading.
