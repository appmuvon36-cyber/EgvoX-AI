import { FreelancerServiceDetailView } from '@/apps/web/marketplace/FreelancerServiceDetailView';

export default async function FreelancerServiceDetailPage({params}:{params:Promise<{slug:string}>}) {
  const {slug}=await params;
  return <FreelancerServiceDetailView slug={slug}/>;
}
