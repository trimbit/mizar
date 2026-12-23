declare module '*/play/PlayApp.vue' {
  import type { DefineComponent, SlotsType } from 'vue';

  interface PlayAppEmits {
    (e: 'streaming-change', streaming: boolean): void;
  }

  const component: DefineComponent<
    {},
    {},
    {},
    {},
    {},
    any,
    any,
    { 'streaming-change': (streaming: boolean) => void },
    string,
    {},
    {},
    {},
    SlotsType<{ navbar?: () => unknown }>
  >;
  export default component;
}
