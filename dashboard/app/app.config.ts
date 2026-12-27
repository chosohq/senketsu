export default defineAppConfig({
  ui: {
    colors: { primary: 'blood', neutral: 'stone' },
    button: {
      slots: { base: 'control', leadingIcon: 'control-icon', trailingIcon: 'control-icon' },
      variants: { variant: { outline: 'control-outline', solid: 'control-solid' } },
    },
    select: {
      slots: {
        base: 'control control-outline picker',
        leadingIcon: 'control-icon',
        trailingIcon: 'picker-chevron',
        content: 'picker-menu',
        item: 'picker-item',
        itemTrailingIcon: 'text-primary',
        itemDescription: 'text-xs text-muted',
      },
      defaultVariants: { position: 'popper' },
    },
    input: { slots: { base: 'control control-outline text-field', leadingIcon: 'control-icon' } },
    textarea: { slots: { root: 'w-full', base: 'control-outline editor' } },
    checkbox: { slots: { root: 'items-center', label: 'text-[13px]', base: 'rounded-[4px]' } },
    tabs: {
      slots: {
        list: 'tab-strip',
        indicator: 'tab-indicator',
        trigger: 'tab-trigger',
        leadingIcon: 'control-icon',
      },
    },
    modal: { slots: { title: 'text-base font-semibold tracking-tight', description: 'text-[13px]' } },
  },
})
