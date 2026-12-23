declare module '*/play/PlayApp.vue' {
  import type { DefineComponent, SlotsType } from 'vue';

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
