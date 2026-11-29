import { FreelancerPublicProfileView } from '@/apps/web/marketplace/FreelancerPublicProfileView';

export default async function FreelancerProfilePage({params}:{params:Promise<{username:string}>}) {
  const {username}=await params;
  return <FreelancerPublicProfileView username={username}/>;
}
