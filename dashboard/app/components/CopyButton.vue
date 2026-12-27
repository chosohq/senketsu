<script setup lang="ts">
const { value } = defineProps<{ value: string, label?: string, title?: string }>()
const toast = useToast()
async function copy() {
  try {
    await navigator.clipboard.writeText(value)
    toast.add({ title: 'Copied to clipboard', icon: 'i-lucide-check' })
  } catch {
    toast.add({ title: 'Clipboard access denied', color: 'error' })
  }
}
</script>

<template>
  <UButton :label :title="title || label || 'Copy'" :aria-label="title || label || 'Copy'" icon="i-lucide-copy"
    color="neutral" :variant="label ? 'outline' : 'ghost'" @click="copy" />
</template>
