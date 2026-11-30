import { Redirect } from 'expo-router';
import { useAuth } from '../src/auth';
import { configError } from '../src/config';
import { Body, Loading, Notice, Screen } from '../src/ui';

export default function Index() {
  const { ready, session } = useAuth();
  if (configError) return <Screen title="Configuration required"><Notice error={configError} /><Body>No demo data is shown when the app is not connected to the EgvoX API.</Body></Screen>;
  if (!ready) return <Loading />;
  return <Redirect href={session ? '/(tabs)' : '/login'} />;
}
