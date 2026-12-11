<script lang="ts">
  import type { DataAttrs } from "../../lib/attrs";
  let { src, alt, actual = false, onerror, imageTestId, ...attrs }: {
    src: string; alt: string; actual?: boolean; onerror?: () => void; imageTestId?: string;
  } & DataAttrs = $props();

  let drag: { pointer: number; x: number; y: number; left: number; top: number } | undefined;

  function startPan(event: PointerEvent & { currentTarget: HTMLDivElement }) {
    const stage = event.currentTarget;
    if (!actual || event.pointerType !== "mouse" || event.button !== 0 ||
        (stage.scrollWidth <= stage.clientWidth && stage.scrollHeight <= stage.clientHeight)) return;
    event.preventDefault();
    stage.setPointerCapture(event.pointerId);
    drag = { pointer: event.pointerId, x: event.clientX, y: event.clientY, left: stage.scrollLeft, top: stage.scrollTop };
  }

  function pan(event: PointerEvent & { currentTarget: HTMLDivElement }) {
    if (drag?.pointer !== event.pointerId) return;
    event.currentTarget.scrollTo(drag.left + drag.x - event.clientX, drag.top + drag.y - event.clientY);
  }
</script>

<div class="stage scroll-region" class:actual role="presentation" {...attrs}
  onpointerdown={startPan} onpointermove={pan} onlostpointercapture={() => drag = undefined}>
  <img data-testid={imageTestId} {src} {alt} class:actual {onerror} draggable="false" />
</div>

<style>
  .stage { flex: 1; min-height: 0; height: 100%; overflow: auto; display: flex; padding: 16px; background: var(--surface); }
  img { display: block; margin: auto; max-width: 100%; max-height: 100%; object-fit: contain; border-radius: var(--radius); background: var(--bg); }
  .stage.actual { cursor: grab; }
  .stage.actual:active { cursor: grabbing; }
  img.actual { flex: none; max-width: none; max-height: none; }
</style>
