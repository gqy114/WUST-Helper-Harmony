import { SyntheticModule } from 'node:vm';

export function credentialVaultModule(context) {
  const saved = new Map();
  return new SyntheticModule(['CredentialVault'], function () {
    this.setExport('CredentialVault', {
      read: async key => saved.get(key) ?? '',
      write: async (key, value) => value ? saved.set(key, value) : saved.delete(key),
    });
  }, context ? { context } : undefined);
}
